require 'json'
require 'nokogiri'

# Search engine and social network metadata of the pages.
# After changing the rules for articles remove the stored `seo` fields (see CLAUDE.md).
# It only reads the texts; the one change to them, demote_headings, is made when they are saved.
module SEO
  SITE_NAME = 'Gold Search'.freeze
  DESCRIPTION_LENGTH = 160
  # Shorter texts (an empty article) say nothing about the page.
  MIN_TEXT = 50

  # The visible text of an HTML fragment, without headings.
  def self.text(html)
    fragment = Nokogiri::HTML5.fragment(html.to_s)
    fragment.css('h1, h2, h3, h4, h5, h6, script, style').each(&:remove)
    fragment.css('p, li, br, div, td').each { |node| node.add_next_sibling(' ') }
    fragment.text.gsub(/[[:space:]]+/, ' ').strip
  end

  def self.truncate(text, length = DESCRIPTION_LENGTH)
    return text if text.length <= length

    cut = text[0, length]
    cut = cut[0, cut.rindex(' ')] if cut.rindex(' ')
    cut.sub(/[[:punct:][:space:]]+\z/, '') + '…'
  end

  # Description of a page: its own text, after `prefix`. nil when the text says too little.
  def self.description(html, prefix:)
    body = text(html)
    truncate("#{prefix}. #{body}") if body.length >= MIN_TEXT
  end

  # What has to be parsed out of an article. The admin panel stores it in the translation as
  # `seo`, so that it is not worked out again on every request.
  # fields: one translation of the article, with symbol keys (or a BSON::Document).
  def self.meta(fields)
    { 'description' => description(fields[:body], prefix: fields[:title]),
      'image' => first_image(fields[:body]) }.compact
  end

  def self.first_image(html)
    Nokogiri::HTML5.fragment(html.to_s).at_css('img[src]')&.[]('src')
  end

  # The page has its own <h1>, so texts must not: headings of that level are saved as <h2>.
  # Only the tags change, the rest of the HTML stays as it is.
  def self.demote_headings(html)
    html.gsub(%r{<(/?)h1(?=[\s/>])}i, '<\\1h2')
  end

  # JSON for a <script> tag: "<" is escaped so that no text can close the tag.
  def self.json_ld(data)
    JSON.generate({ '@context' => 'https://schema.org' }.merge(data)).gsub('<', '\u003c')
  end
end
