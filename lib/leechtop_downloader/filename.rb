# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'down'
require 'sorbet-runtime'

module LeechtopDownloader
  # Turns file names that come from the network (the page title or the Content-Disposition header) into
  # names that are safe to create inside the destination directory.
  module Filename
    extend T::Sig

    # Path separators cannot be part of a file name: a name containing them would write outside the
    # destination directory. Control characters (NUL, newlines, the escape character of terminal sequences)
    # would make the file system call raise, or garble the terminal when the name is printed.
    UNSAFE_CHARACTERS = %r{[/\\[:cntrl:]]}
    # Leading dots would make the file a hidden one (+.profile+), or name the directory itself (+.+, +..+).
    LEADING_DOTS = /\A\.+/
    # Longest name, in bytes. File systems allow 255 bytes; the rest is left for the suffix of the partial
    # file and for the counter of LT-REQ-006.
    MAX_BYTES = 240
    # Longest extension, in bytes, that is kept when a name is shortened.
    MAX_EXTENSION_BYTES = 16
    private_constant :UNSAFE_CHARACTERS, :LEADING_DOTS, :MAX_BYTES, :MAX_EXTENSION_BYTES

    # Makes a single, visible file name of at most 240 bytes out of a name suggested by the remote server:
    # surrounding whitespace is removed, invalid bytes, path separators and control characters are replaced
    # with an underscore, leading dots are replaced with one underscore, and a name that is too long is
    # shortened, keeping its extension.
    # @param name [String] The file name suggested by the remote server.
    # @return [String] The safe name; empty when +name+ is empty or blank.
    sig { params(name: String).returns(String) }
    def self.sanitize(name)
      shorten(name.scrub('_').strip.gsub(UNSAFE_CHARACTERS, '_').sub(LEADING_DOTS, '_'))
    end

    # The name to save a download as: the name shown on the page (the one existing files are looked up by), else
    # the name the server sent, else a name made from the current UTC time (LT-REQ-005).
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The downloaded stream.
    # @param page_filename [String] The name of the file shown on the page.
    # @return [String] The (sanitized) file name.
    sig { params(io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO), page_filename: String).returns(String) }
    def self.for_download(io, page_filename)
      # Seconds since the Unix epoch, which counts from 1970-01-01 00:00 UTC whatever the local time zone.
      names = [page_filename, server_filename(io)].map { |name| sanitize(name) }
      names.find { |name| !name.empty? } || "leechtop_#{Time.now.strftime('%s')}.bin"
    end

    # Fixes mojibake (UTF-8 bytes that were decoded as ISO-8859-1) back to valid UTF-8.
    # @param name [String] The possibly corrupted string.
    # @return [String] The repaired string, or +name+ itself when it is not mojibake.
    sig { params(name: String).returns(String) }
    def self.repair_encoding(name)
      fixed = name.encode(Encoding::ISO_8859_1).force_encoding(Encoding::UTF_8)
      fixed.valid_encoding? ? fixed : name
    rescue EncodingError
      name
    end

    # The name the server sent for a download, with its encoding repaired: the file name of its
    # Content-Disposition header, else the last segment of the URL that answered (the last one, after redirects).
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The downloaded stream.
    # @return [String] The name, or an empty string when the stream is not a download that Down opened, or
    #   neither the header nor the URL names a file.
    sig { params(io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO)).returns(String) }
    def self.server_filename(io)
      return '' unless io.is_a?(Down::ChunkedIO)

      response = io.data
      header_name = Down::Utils.filename_from_content_disposition(response.fetch(:headers)['Content-Disposition'])
      repair_encoding((header_name || Down::Utils.filename_from_path(response.fetch(:response).uri.path)).to_s)
    end

    # Shortens a name to MAX_BYTES bytes, keeping its extension and never cutting a character in half.
    # @param name [String] The file name.
    # @return [String] The name, at most MAX_BYTES bytes long.
    sig { params(name: String).returns(String) }
    def self.shorten(name)
      extension = File.extname(name)
      extension = '' if extension.bytesize > MAX_EXTENSION_BYTES
      stem = name.delete_suffix(extension)
      stem = stem.chop while "#{stem}#{extension}".bytesize > MAX_BYTES
      "#{stem}#{extension}"
    end

    private_class_method :server_filename, :shorten
  end
end
