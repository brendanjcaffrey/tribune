# frozen_string_literal: true

require 'nokogiri'
require 'zip'

# pulls the readable text out of an epub, for the content search index.
module EpubText
  CONTAINER_PATH = 'META-INF/container.xml'

  # elements a reader sees a break at. without one, the last word of a paragraph
  # runs into the first word of the next and makes a word that was never on the
  # page
  BLOCK_ELEMENTS = %w[
    address article aside blockquote br dd div dl dt figcaption figure footer
    h1 h2 h3 h4 h5 h6 header hr li main nav ol p pre section table td th tr ul
  ].freeze

  # head carries the title, which is indexed from the newsletter row instead, and
  # script & style are never read by anyone
  UNREADABLE_ELEMENTS = 'head, script, style'

  module_function

  # returns the whole document as plain text, with a newline where a reader
  # would see a break
  def extract(epub_path)
    Zip::File.open(epub_path) do |zip|
      package = package_path(zip)
      to_text(zip.read(content_document_path(zip, package)))
    end
  end

  def package_path(zip)
    container = Nokogiri::XML(zip.read(CONTAINER_PATH))
    container.remove_namespaces!
    path = container.at_xpath('//rootfile/@full-path')&.value
    raise "#{CONTAINER_PATH} names no rootfile" if path.nil? || path.empty?

    path
  end

  def content_document_path(zip, package_path)
    package = Nokogiri::XML(zip.read(package_path))
    package.remove_namespaces!

    # the spine is the reading order, and there is only ever one thing in it
    idref = package.at_xpath('//spine/itemref/@idref')&.value
    item = package.xpath('//manifest/item').find { |candidate| candidate['id'] == idref }
    href = item && item['href']
    raise "#{package_path} has no content document in its spine" if href.nil? || href.empty?

    dir = File.dirname(package_path)
    dir == '.' ? href : File.join(dir, href)
  end

  def to_text(html)
    doc = Nokogiri::HTML(html)
    doc.css(UNREADABLE_ELEMENTS).remove
    lift_alt_text(doc)
    break_blocks(doc)
    squeeze(doc.text)
  end

  def lift_alt_text(doc)
    doc.css('img[alt], area[alt]').each do |node|
      alt = node['alt'].to_s.strip
      next if alt.empty?

      node.add_previous_sibling(Nokogiri::XML::Text.new(" #{alt} ", doc))
    end
  end

  def break_blocks(doc)
    doc.css(BLOCK_ELEMENTS.join(', ')).each do |node|
      node.add_next_sibling(Nokogiri::XML::Text.new("\n", doc))
    end
  end

  def squeeze(text)
    text.split("\n").map { |line| line.gsub(/\s+/, ' ').strip }.reject(&:empty?).join("\n")
  end
end
