# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'down'
require 'json'
require 'nokogiri'
require 'sorbet-runtime'
require 'uri'

require_relative 'client/download_error'
require_relative 'client/extraction_error'
require_relative 'client/page_request'

module LeechtopDownloader
  # Client handles the network requests to Leechtop.
  class Client
    extend T::Sig

    # The endpoint that hands out the direct link of a file.
    AJAX_URL = 'https://leechtop.com/wp-admin/admin-ajax.php'
    # Matches the links that point to a file page on leechtop.com (scheme and host in any letter case).
    LEECHTOP_URL = %r{\Ahttps?://(?:www\.)?leechtop\.com/}i
    # Pages are parsed as UTF-8, whatever charset they declare.
    HTML_ENCODING = 'UTF-8'
    private_constant :AJAX_URL, :HTML_ENCODING
    public_constant :LEECHTOP_URL

    # LT-REQ-002, LT-REQ-003
    # Opens the download of the file of a page. Nothing is buffered, neither in memory nor in a temporary file
    # (BUG-LT-018): the body is read from the network as the returned stream is read, and the caller closes
    # the stream.
    # @param url [String] The URL of the file page.
    # @return [IO, StringIO, Tempfile, Down::ChunkedIO] The opened download.
    sig { params(url: String).returns(T.any(IO, StringIO, Tempfile, Down::ChunkedIO)) }
    def self.download(url)
      translate_errors { download_direct(extract_direct_url(url)) }
    end

    # Opens the download of a file by extracting the direct link from the page HTML (see download).
    # @param html [String] The HTML content of the page.
    # @return [IO, StringIO, Tempfile, Down::ChunkedIO] The opened download.
    sig { params(html: String).returns(T.any(IO, StringIO, Tempfile, Down::ChunkedIO)) }
    def self.download_from_html(html)
      translate_errors { download_direct(fetch_ajax_direct_link(parse_tokens(html))) }
    end

    # Fetches the HTML and metadata (filename) from a given URL.
    # @param url [String] The URL to fetch.
    # @return [Hash{Symbol => String}] The parsed metadata including html and filename.
    sig { params(url: String).returns(T::Hash[Symbol, String]) }
    def self.fetch_metadata(url)
      html = fetch_html(url)
      title = parse_html(html).at_css('h4.mb-2')
      { html: html, filename: title ? title.text.strip : '' }
    end

    # Extracts the direct URL from the page HTML via AJAX.
    # @param url [String] The URL to fetch.
    # @return [String] The extracted direct URL.
    sig { params(url: String).returns(String) }
    def self.extract_direct_url(url)
      fetch_ajax_direct_link(parse_tokens(fetch_html(url)))
    end

    # Fetches the raw HTML content from a URL, following up to REDIRECT_LIMIT redirects.
    # @param url [String] The URL to fetch.
    # @return [String] The HTML content.
    # @raise [DownloadError] when the page cannot be loaded.
    sig { params(url: String).returns(String) }
    def self.fetch_html(url)
      PageRequest.get(url)
    end

    # Parses the necessary tokens from the given HTML string.
    # @param html [String] The HTML content.
    # @return [Hash{Symbol => String}] The extracted tokens.
    sig { params(html: String).returns(T::Hash[Symbol, String]) }
    def self.parse_tokens(html)
      { **button_tokens(parse_html(html)), nonce: page_nonce(html) }
    end

    # Submits the parsed tokens via AJAX to obtain the direct download link.
    # @param tokens [Hash{Symbol => String}] The extracted tokens.
    # @return [String] The direct download link.
    sig { params(tokens: T::Hash[Symbol, String]).returns(String) }
    def self.fetch_ajax_direct_link(tokens)
      parse_ajax_response(PageRequest.post(AJAX_URL, { action: 'z_do_ajax', _action: 'directDownload' }.merge(tokens)))
    end

    # Parses the AJAX response to extract the direct link.
    # @param body [String] The JSON string.
    # @return [String] The extracted direct download link.
    # @raise [ExtractionError] when the server refuses to give the direct link.
    sig { params(body: String).returns(String) }
    def self.parse_ajax_response(body)
      json = JSON.parse(body)
      direct_link = json['mes']
      return direct_link if direct_link.instance_of?(String) && !direct_link.eql?('no')

      raise(ExtractionError, "Server rejected download request: #{json}")
    end

    # Extracts all Leechtop links from a given page HTML: every link is resolved against the URL of the page
    # (so relative and protocol-relative links count, with their scheme and host in lower case), and a link that
    # appears several times is returned once.
    # @param url [String] The URL to fetch.
    # @return [Array<String>] The extracted URLs.
    sig { params(url: String).returns(T::Array[String]) }
    def self.extract_page_links(url)
      links = parse_html(fetch_html(url)).css('a[href]').filter_map { |anchor| leechtop_link(url, anchor['href']) }
      links.uniq
    end

    # Resolves a link found on a page against the URL of that page.
    # @param page_url [String] The URL of the page.
    # @param href [String] The link, as written in the page.
    # @return [String, nil] The absolute link if it points to leechtop.com, nil for any other or invalid link.
    sig { params(page_url: String, href: String).returns(T.nilable(String)) }
    def self.leechtop_link(page_url, href)
      link = URI.join(page_url, href.strip).normalize.to_str
      link if link.match?(LEECHTOP_URL)
    rescue URI::Error
      nil
    end

    # Parses an HTML document as UTF-8.
    # @param html [String] The HTML content.
    # @return [Nokogiri::HTML4::Document] The parsed document.
    sig { params(html: String).returns(Nokogiri::HTML4::Document) }
    def self.parse_html(html)
      Nokogiri::HTML(html, nil, HTML_ENCODING)
    end

    # Reads the tokens of the download button.
    # @param document [Nokogiri::HTML4::Document] The parsed page.
    # @return [Hash{Symbol => String}] The +p+ and +mb+ tokens.
    # @raise [ExtractionError] when the page has no download button, or the button has no tokens.
    sig { params(document: Nokogiri::HTML4::Document).returns(T::Hash[Symbol, String]) }
    def self.button_tokens(document)
      button = document.at_css('.go-download-direct')
      raise(ExtractionError, 'Could not find download button in HTML') unless button

      tokens = { p: button['data-p'], mb: button['data-mb'] }
      raise(ExtractionError, 'Could not find the tokens of the download button') if tokens.value?(nil)

      tokens
    end

    # Reads the nonce the page passes to its scripts.
    # @param html [String] The HTML content.
    # @return [String] The nonce.
    # @raise [ExtractionError] when the page passes no nonce.
    sig { params(html: String).returns(String) }
    def self.page_nonce(html)
      html[/"nonce":"([^"]+)"/, 1] || raise(ExtractionError, 'Could not extract nonce from page')
    end

    # Opens the download of the file behind a direct link, following its redirects. The stream cannot be
    # rewound: Down would otherwise keep a copy of everything that was read in a temporary file.
    # @param direct_url [String] The direct link.
    # @return [IO, StringIO, Tempfile, Down::ChunkedIO] The opened download.
    sig { params(direct_url: String).returns(T.any(IO, StringIO, Tempfile, Down::ChunkedIO)) }
    def self.download_direct(direct_url)
      Down.open(direct_url, open_timeout: 10, read_timeout: 60, rewindable: false)
    end

    # Opens a download and reports every failure as a DownloadError with a readable message.
    # @yieldreturn [IO, StringIO, Tempfile, Down::ChunkedIO] The opened download.
    # @return [IO, StringIO, Tempfile, Down::ChunkedIO] The opened download.
    # @raise [DownloadError] when the download cannot be opened for any reason.
    sig { type_parameters(:U).params(blk: T.proc.returns(T.type_parameter(:U))).returns(T.type_parameter(:U)) }
    def self.translate_errors(&blk)
      yield
    rescue StandardError => error
      raise(DownloadError, DownloadError.describe(error))
    end

    private_class_method :leechtop_link, :parse_html, :button_tokens, :page_nonce, :download_direct, :translate_errors
  end
end
