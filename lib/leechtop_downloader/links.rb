# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'sorbet-runtime'
require 'uri'

module LeechtopDownloader
  # Reads the URLs the user asks for: from the command line, or from a text file of links.
  module Links
    extend T::Sig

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
  end
end
