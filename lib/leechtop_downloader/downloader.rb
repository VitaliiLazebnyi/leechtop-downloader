# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'down'
require 'fileutils'
require 'sorbet-runtime'
require 'uri'

require_relative 'client/download_error'
require_relative 'size_limit'

module LeechtopDownloader
  # Downloads leechtop.com files, either from their page URL or from every leechtop.com link on another page.
  class Downloader < T::Struct
    extend T::Sig

    # @return [Boolean] Whether to skip files that already exist in the destination.
    const :skip_existing, T::Boolean
    # @return [String] The download destination directory.
    const :destination, String
    # @return [Integer, nil] The largest size of a downloaded file in bytes; nil for no limit (BUG-LT-018).
    const :max_size, T.nilable(Integer), default: SizeLimit::DEFAULT_BYTES
    # @return [Integer] How many URLs (or files of links) could not be processed so far.
    prop :failures, Integer, default: 0

    # The byte order mark some editors (Windows Notepad) put at the start of a UTF-8 file.
    BYTE_ORDER_MARK = "\uFEFF"
    # Starts a comment line in a file of links.
    COMMENT = '#'
    private_constant :BYTE_ORDER_MARK, :COMMENT

    # The URLs an argument stands for: the lines of the file it names (read as UTF-8, whatever the locale),
    # or the argument itself. Empty lines and comment lines (starting with +#+) are left out, a byte order
    # mark is dropped, and bytes that are not UTF-8 are replaced, so that such a line is reported as an invalid
    # URL instead of stopping the run.
    # @param arg [String] A URL, or the path of a text file with one URL per line.
    # @return [Array<String>] The URLs.
    sig { params(arg: String).returns(T::Array[String]) }
    def self.urls_in(arg)
      return [arg] unless File.file?(arg)

      File.foreach(arg, chomp: true, encoding: Encoding::UTF_8).filter_map do |line|
        link = line.scrub.delete_prefix(BYTE_ORDER_MARK).strip
        link unless link.empty? || link.start_with?(COMMENT)
      end
    end

    # The URL this tool requests for a string: the string itself when it is a valid http or https URL with a
    # host, with its scheme and host in lower case.
    # @param input [String] The string.
    # @return [String, nil] The normalized URL, or nil when the string is not an http(s) URL.
    sig { params(input: String).returns(T.nilable(String)) }
    def self.web_url(input)
      uri = URI.parse(input).normalize
      uri.to_str if uri.is_a?(URI::HTTP) && !uri.host.to_s.empty?
    rescue URI::Error
      nil
    end

    # The HTML of a file page and the (sanitized) name of the file it shows.
    # @param url [String] The URL of the file page.
    # @return [Array(String, String)] The HTML and the file name.
    sig { params(url: String).returns([String, String]) }
    def self.page(url)
      metadata = Client.fetch_metadata(url)
      [metadata.fetch(:html), Filename.sanitize(metadata.fetch(:filename))]
    end

    # The line that reports a failed download. A connection that fails while the file is read (an error of
    # Down, now that the file is streamed, BUG-LT-018) is worded like a download that cannot be opened.
    # @param url [String] The URL of the file page.
    # @param error [StandardError] The failure.
    # @return [String] The line to print.
    sig { params(url: String, error: StandardError).returns(String) }
    def self.failure(url, error)
      reason = error.is_a?(Down::Error) ? Client::DownloadError.describe(error) : error
      "Error downloading #{url}: #{reason}"
    end

    # Processes every CLI argument, downloading into the destination directory (created when it is missing).
    # @param args [Array<String>] The arguments: URLs, or text files with one URL per line.
    # @raise [SystemCallError] when the destination directory cannot be created.
    sig { params(args: T::Array[String]).void }
    def process_all(args)
      FileUtils.mkdir_p(destination)
      args.each { |arg| process_argument(arg) }
    end

    # Processes a single CLI argument: a URL, or a text file with one URL per line.
    # @param arg [String] The argument string.
    sig { params(arg: String).void }
    def process_argument(arg)
      Downloader.urls_in(arg).each { |url| process(url) }
    rescue SystemCallError => error
      report_failure("Error reading #{arg}: #{error}")
    end

    # LT-REQ-002: downloads a leechtop.com file page, or every leechtop.com link found on any other page.
    # Failures are printed and counted; they never stop the downloads of the other URLs.
    # @param input [String] The URL string.
    sig { params(input: String).void }
    def process(input)
      url = Downloader.web_url(input)
      return report_failure("Error: #{input} is neither an existing file nor an http(s) URL.") unless url

      url.match?(Client::LEECHTOP_URL) ? download(url) : download_links(url)
    end

    private

    # Downloads every leechtop.com link found on a page.
    # @param url [String] The URL of the page.
    sig { params(url: String).void }
    def download_links(url)
      puts("Fetching links from: #{url}")
      download_all(Client.extract_page_links(url), url)
    rescue StandardError => error
      report_failure("Error fetching links from #{url}: #{error}")
    end

    # Downloads the leechtop.com links found on a page.
    # @param links [Array<String>] The links.
    # @param page_url [String] The URL of the page they were found on.
    sig { params(links: T::Array[String], page_url: String).void }
    def download_all(links, page_url)
      return puts("No leechtop.com links found on #{page_url}") if links.empty?

      puts("Found #{links.size} leechtop.com link(s). Downloading...")
      links.each { |link| download(link) }
    end

    # Downloads a single file page. Whatever fails (the network, the page, the file system) is reported, so
    # that the next URL is still processed.
    # @param url [String] The URL of the file page.
    sig { params(url: String).void }
    def download(url)
      puts("Downloading: #{url}\nBypassing countdown and extracting direct link...")
      html, filename = Downloader.page(url)
      save(html, filename) unless skip?(filename)
    rescue StandardError => error
      report_failure(Downloader.failure(url, error))
    end

    # Checks if a download should be skipped because the file already exists.
    # @param filename [String] The name of the file, or an empty string when it is not known.
    # @return [Boolean] true if the download should be skipped, false otherwise.
    sig { params(filename: String).returns(T::Boolean) }
    def skip?(filename)
      return false unless skip_existing && !filename.empty? && File.exist?(File.join(destination, filename))

      puts("File #{filename} already exists. Skipping.")
      true
    end

    # Downloads the file of a page into the destination directory, and closes the download.
    # @param html [String] The HTML of the file page.
    # @param filename [String] The name of the file shown on the page.
    sig { params(html: String, filename: String).void }
    def save(html, filename)
      puts("Starting download of file: #{filename.empty? ? 'unknown' : filename}...")
      io = Client.download_from_html(html)
      begin
        bytes_written, saved_name = transfer(io, Filename.for_download(io, filename))
        puts("Successfully downloaded #{saved_name} (#{bytes_written} bytes)")
      ensure
        FileManager.discard(io)
      end
    end

    # Streams an opened download straight into the destination directory (BUG-LT-018). A file larger than the
    # size limit is refused: before anything is read when the server announces its size, else as soon as more
    # bytes than the limit were received.
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The opened download.
    # @param filename [String] The name to save the file as.
    # @return [Array<Integer, String>] The number of bytes written and the name the file was saved as.
    # @raise [SizeLimit::Exceeded] when the file is larger than the size limit.
    # @raise [Down::Error] when the connection fails while the file is read.
    sig { params(io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO), filename: String).returns([Integer, String]) }
    def transfer(io, filename)
      limit = SizeLimit.new(bytes: max_size)
      limit.check_announced(io)
      FileManager.save_stream(io, filename, destination) { |size| limit.check_received(size) }
    end

    # Prints a failure and counts it.
    # @param message [String] The message to print.
    sig { params(message: String).void }
    def report_failure(message)
      self.failures += 1
      puts(message)
    end
  end
end
