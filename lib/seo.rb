# Search engine requirements for the pages.
module SEO
  # The page has its own <h1>, so texts must not: headings of that level are saved as <h2>.
  # Only the tags change, the rest of the HTML stays as it is.
  def self.demote_headings(html)
    html.gsub(%r{<(/?)h1(?=[\s/>])}i, '<\\1h2')
  end
end
