# frozen_string_literal: true

require 'rspec'
require 'rspec/temp_dir'

ENV['RACK_ENV'] = 'test'

# server.rb is what points que & the config at the test database
require_relative '../server'
require_relative '../jobs/index_newsletter_text_job'

# the specs run inside one transaction, so CURRENT_TIMESTAMP is the same instant
# from start to finish. epub_updated_at is therefore set as an offset from it:
# a negative one is an epub written before this sweep, a positive one after
CREATE_INDEXABLE_NEWSLETTER_QUERY = <<~SQL
  INSERT INTO newsletters (id, title, author, source_id, source_mime_type, deleted, epub_updated_at)
  VALUES ($1, $2, $3, $4, $5, $6, CURRENT_TIMESTAMP + make_interval(secs => $7));
SQL
TOUCH_EPUB_QUERY = 'UPDATE newsletters SET epub_updated_at = CURRENT_TIMESTAMP + make_interval(secs => $2) WHERE id = $1;'
INDEXED_TEXT_QUERY = 'SELECT text, indexed_at FROM newsletter_texts WHERE newsletter_id = $1;'
INDEXED_IDS_QUERY = 'SELECT newsletter_id FROM newsletter_texts ORDER BY newsletter_id;'
MATCHING_IDS_QUERY = <<~SQL
  SELECT newsletter_id FROM newsletter_texts
  WHERE search_vector @@ websearch_to_tsquery('english', $1)
  ORDER BY newsletter_id;
SQL

RSpec.describe IndexNewsletterTextJob do
  include_context 'uses temp dir'

  def exec(sql, params = [])
    DB_POOL.with { |conn| conn.exec_params(sql, params) }.to_a
  end

  def create_newsletter(id, title: "t#{id}", author: "a#{id}", mime_type: HTML_MIME_TYPE, deleted: false, epub_age: -3600)
    exec(CREATE_INDEXABLE_NEWSLETTER_QUERY, [id, title, author, "si#{id}", mime_type, deleted, epub_age])
  end

  def write_epub(id, html, title: "t#{id}", author: "a#{id}")
    Epub.generate(title, author, html, File.join(temp_dir, "#{id}.epub"))
  end

  def indexed(id)
    exec(INDEXED_TEXT_QUERY, [id]).first
  end

  def indexed_ids
    exec(INDEXED_IDS_QUERY).map { |row| row['newsletter_id'].to_i }
  end

  def matching_ids(query)
    exec(MATCHING_IDS_QUERY, [query]).map { |row| row['newsletter_id'].to_i }
  end

  before do
    # the database settings are already baked into DB_POOL, which is what que
    # runs through, so the only thing the job needs from the config is where the
    # epubs are kept
    allow(Config).to receive(:load).and_return(Config.new(newsletters_dir: temp_dir))
    DB_POOL.with { |conn| conn.exec('BEGIN') }
  end

  after do
    DB_POOL.with { |conn| conn.exec('ROLLBACK') }
  end

  it 'indexes a newsletter that has never been indexed' do
    create_newsletter(1)
    write_epub(1, '<p>An article about hydroelectric dams.</p>')

    described_class.run

    expect(indexed(1)['text']).to include('An article about hydroelectric dams.')
  end

  it 'indexes the title and the author alongside the document' do
    create_newsletter(1, title: 'Reservoir Silting', author: 'Jane Author')
    write_epub(1, '<p>An article about hydroelectric dams.</p>', title: 'Reservoir Silting', author: 'Jane Author')

    described_class.run

    expect(matching_ids('silting')).to eq([1])
    expect(matching_ids('Jane Author')).to eq([1])
  end

  # the vector is built with the english configuration, so a word is found by any
  # of its forms rather than only the one that happened to be typed
  it 'stores a search vector that matches another form of the same word' do
    create_newsletter(1)
    write_epub(1, '<p>An article about hydroelectric dams.</p>')

    described_class.run

    expect(matching_ids('dam')).to eq([1])
  end

  it 'indexes a newsletter saved as a pdf from its epub like any other' do
    create_newsletter(1, mime_type: PDF_MIME_TYPE)
    write_epub(1, '<p>The pages of a scanned report on reservoir silting.</p>')

    described_class.run

    expect(matching_ids('reservoir')).to eq([1])
  end

  # an epub with nothing readable in it is still a newsletter with a title, and a
  # title is more than nothing to find it by
  it 'still indexes the title of a newsletter whose epub has no text in it' do
    create_newsletter(1, title: 'Reservoir Silting', author: 'Jane Author')
    write_epub(1, '<p></p>', title: 'Reservoir Silting', author: 'Jane Author')

    described_class.run

    expect(matching_ids('silting')).to eq([1])
  end

  # deleted newsletters stay searchable material. whether a search returns one is
  # a question for the endpoint, not for what gets indexed
  it 'indexes a deleted newsletter too' do
    create_newsletter(1, deleted: true)
    write_epub(1, '<p>An article about hydroelectric dams.</p>')

    described_class.run

    expect(matching_ids('dams')).to eq([1])
  end

  it 're-indexes a newsletter whose epub is newer than its index entry' do
    create_newsletter(1)
    write_epub(1, '<p>The first version of the article.</p>')
    described_class.run

    write_epub(1, '<p>The second version of the article.</p>')
    exec(TOUCH_EPUB_QUERY, [1, 5])
    described_class.run

    expect(indexed(1)['text']).to include('The second version of the article.')
    expect(indexed(1)['text']).not_to include('The first version')
  end

  it 'leaves alone a newsletter already indexed at its current epub' do
    create_newsletter(1)
    write_epub(1, '<p>The first version of the article.</p>')
    described_class.run
    first_run = indexed(1)

    # a stale sweep would pick the new file up; a correct one never looks, because
    # nothing said the epub had moved
    write_epub(1, '<p>The second version of the article.</p>')
    described_class.run

    expect(indexed(1)['text']).to eq(first_run['text'])
    expect(indexed(1)['indexed_at']).to eq(first_run['indexed_at'])
  end

  # extraction that failed leaves a newsletter with a timestamp & no epub. it has
  # to be recorded, or the sweep spends every tick on it and never gets past
  it 'records a newsletter with no epub on disk rather than coming back for it' do
    create_newsletter(1)

    described_class.run
    expect(indexed(1)['text']).to eq('')

    first_run = indexed(1)
    described_class.run
    expect(indexed(1)['indexed_at']).to eq(first_run['indexed_at'])
  end

  it 'records a newsletter whose epub cannot be read' do
    create_newsletter(1)
    create_newsletter(2)
    File.write(File.join(temp_dir, '1.epub'), 'this is not an archive')
    write_epub(2, '<p>An article about hydroelectric dams.</p>')

    described_class.run

    # the unreadable one is recorded empty & the rest of the batch still lands
    expect(indexed(1)['text']).to eq('')
    expect(matching_ids('dams')).to eq([2])
  end

  # the bound is what stops a backfill holding a worker that epub extraction also
  # needs. the newest epubs go first, so a page saved during a backfill is
  # searchable before the backlog is finished
  it 'indexes no more than a batch in one run, newest epub first' do
    (1..3).each do |id|
      create_newsletter(id, epub_age: -id * 60)
      write_epub(id, "<p>Article number #{id}.</p>")
    end

    described_class.run(batch_size: 2)

    expect(indexed_ids).to eq([1, 2])
  end

  it 'works through the whole library over repeated runs' do
    (1..5).each do |id|
      create_newsletter(id, epub_age: -id * 60)
      write_epub(id, "<p>Article number #{id}.</p>")
    end

    3.times { described_class.run(batch_size: 2) }

    expect(indexed_ids).to eq([1, 2, 3, 4, 5])
    # and a fourth run has nothing left to find
    expect { described_class.run(batch_size: 2) }.to output(/up to date/).to_stdout
  end
end
