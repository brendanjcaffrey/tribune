# frozen_string_literal: true

require 'que'
require_relative '../config'
require_relative '../epub_text'

# updates the content search index from the epubs on disk.
#
# que-scheduler runs this every minute: see server/que_schedule.yml.
class IndexNewsletterTextJob < Que::Job
  # max to do in one pass
  BATCH_SIZE = 100

  # disable retry since this is a batch job that will be re-run anyway
  self.maximum_retry_count = 0

  # swept_at is read before any epub is opened, so an epub written while this
  # batch is running still looks newer than the index entry & comes round again
  STALE_NEWSLETTERS_QUERY = <<~SQL
    SELECT n.id,
           n.title,
           n.author,
           to_char(CURRENT_TIMESTAMP, 'YYYY-MM-DD"T"HH24:MI:SS.US') || 'Z' AS swept_at
    FROM newsletters n
    LEFT JOIN newsletter_texts t ON t.newsletter_id = n.id
    WHERE t.newsletter_id IS NULL OR n.epub_updated_at > t.indexed_at
    ORDER BY n.epub_updated_at DESC, n.id DESC
    LIMIT $1;
  SQL

  INDEX_NEWSLETTER_QUERY = <<~SQL
    INSERT INTO newsletter_texts (newsletter_id, text, indexed_at)
    VALUES ($1, $2, $3::timestamptz)
    ON CONFLICT (newsletter_id) DO UPDATE
    SET text = EXCLUDED.text, indexed_at = EXCLUDED.indexed_at;
  SQL

  def run(batch_size: BATCH_SIZE)
    rows = Que.execute(STALE_NEWSLETTERS_QUERY, [batch_size])
    if rows.empty?
      puts 'content search index is up to date'
      return
    end

    rows.each { |row| index(row) }
    puts "indexed #{rows.length} newsletters for content search"
  end

  def index(row)
    id = row[:id]
    text = searchable_text(id, row[:title], row[:author])
    Que.execute(INDEX_NEWSLETTER_QUERY, [id, text, row[:swept_at]])
  end

  def searchable_text(id, title, author)
    body = epub_text(id)
    return '' if body.nil?

    [title.to_s, author.to_s, body].reject(&:empty?).join("\n")
  end

  # returns nil, rather than an empty string, when there was no document to read.
  # an epub that is there and simply has nothing in it still has a title
  def epub_text(id)
    path = epub_path(id)
    # a newsletter whose extraction failed has a timestamp but no epub. record it
    # as indexed & empty rather than coming back for it every minute forever; a
    # later re-push that does produce an epub moves epub_updated_at & brings it
    # back in on its own
    unless File.exist?(path)
      puts "newsletter #{id} has no epub at #{path}, indexing it as empty"
      return nil
    end

    EpubText.extract(path)
  rescue StandardError => e
    # a batch is a hundred newsletters and one unreadable archive must not cost
    # the other ninety nine, nor stall in front of them on every tick. it is
    # recorded like a missing epub, with the reason on the way past
    puts "could not read the epub for newsletter #{id}: #{e.message}"
    nil
  end

  def epub_path(id)
    File.join(config.newsletters_dir, "#{id}.epub")
  end

  def config
    @config ||= Config.load
  end
end
