# frozen_string_literal: true

require 'rspec'
require 'rspec/temp_dir'
require 'zip'

require_relative '../epub'
require_relative '../epub_text'

RSpec.describe EpubText do
  include_context 'uses temp dir'

  let(:epub_path) { File.join(temp_dir, 'article.epub') }

  # the real generator, so what this reads is the shape a saved page actually
  # arrives in rather than a fixture that agrees with the parser by construction
  def generate(html, images: {}, title: 'An Article Title', author: 'Jane Author')
    Epub.generate(title, author, html, epub_path, images)
    described_class.extract(epub_path)
  end

  it 'takes the text of the article out of the epub' do
    text = generate('<p>The first paragraph is about hydroelectric dams.</p>')

    expect(text).to include('The first paragraph is about hydroelectric dams.')
  end

  # everything in the document is indexed: the notes at the back are as readable
  # as the body, so they are as findable
  it 'takes the notes at the back along with the body' do
    text = generate(<<~HTML)
      <p>The body makes a claim<a href="#n1">1</a>.</p>
      <section id="notes"><p id="n1">1. See the report on reservoir silting.</p></section>
    HTML

    expect(text).to include('The body makes a claim')
    expect(text).to include('See the report on reservoir silting.')
  end

  it 'takes the alt text of an image' do
    image_path = File.join(temp_dir, 'uploaded.png')
    File.write(image_path, 'this is a png')
    images = { 'https://example.com/img.png' => { path: image_path, type: 'image/png' } }

    text = generate('<p><img src="https://example.com/img.png" alt="a turbine hall seen from above" /></p>', images: images)

    expect(text).to include('a turbine hall seen from above')
  end

  # without a break here the two paragraphs give up "dams.The", which is a word
  # that was never on the page and matches nothing anyone would type
  it 'keeps the end of one paragraph out of the start of the next' do
    text = generate('<p>It is about dams.</p><p>The second paragraph follows.</p>')

    expect(text).not_to include('dams.The')
    expect(text).to include('It is about dams.')
    expect(text).to include('The second paragraph follows.')
  end

  it 'leaves out a script that happens to have survived extraction' do
    text = generate('<p>Readable prose.</p><script>var tracking = "unreadable";</script>')

    expect(text).to include('Readable prose.')
    expect(text).not_to include('unreadable')
  end

  # an epub a client built for a pdf is not laid out the way the server lays one
  # out, so the content document is found through the package rather than guessed
  it 'follows the package to a content document that is somewhere else' do
    build_epub(epub_path, package: 'EPUB/package.opf', document: 'text/chapter1.xhtml')

    expect(described_class.extract(epub_path)).to include('A page of the pdf, as the client rendered it.')
  end

  it 'refuses an epub whose package names no content document' do
    build_epub(epub_path, package: 'EPUB/package.opf', document: 'text/chapter1.xhtml', spine: false)

    expect { described_class.extract(epub_path) }.to raise_error(/no content document/)
  end

  # hand built rather than generated: the point is a layout the server's own
  # generator never produces
  def build_epub(path, package:, document:, spine: true)
    href = document
    dir = File.dirname(package)
    Zip::File.open(path, create: true) do |zip|
      zip.get_output_stream('mimetype') { |f| f.write('application/epub+zip') }
      zip.get_output_stream('META-INF/container.xml') do |f|
        f.write(<<~XML)
          <?xml version="1.0" encoding="UTF-8"?>
          <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
            <rootfiles><rootfile full-path="#{package}" media-type="application/oebps-package+xml"/></rootfiles>
          </container>
        XML
      end
      zip.get_output_stream(package) do |f|
        f.write(<<~XML)
          <?xml version="1.0" encoding="utf-8"?>
          <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="BookId">
            <metadata><dc:title xmlns:dc="http://purl.org/dc/elements/1.1/">A PDF</dc:title></metadata>
            <manifest><item id="c1" href="#{href}" media-type="application/xhtml+xml"/></manifest>
            <spine>#{'<itemref idref="c1"/>' if spine}</spine>
          </package>
        XML
      end
      zip.get_output_stream(File.join(dir, href)) do |f|
        f.write('<html><body><p>A page of the pdf, as the client rendered it.</p></body></html>')
      end
    end
  end
end
