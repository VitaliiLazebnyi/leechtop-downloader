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
    # Format characters (zero-width spaces, the right-to-left override) would make the name invisible, or show it
    # as another one.
    UNSAFE_CHARACTERS = %r{[/\\[:cntrl:]\p{Cf}]}
    # Leading dots would make the file a hidden one (+.profile+), or name the directory itself (+.+, +..+).
    LEADING_DOTS = /\A\.+/
    # Longest name, in bytes. File systems allow 255 bytes; the rest is left for the suffix of the partial
    # file (23 bytes, see FileManager) and for the counter of LT-REQ-006.
    MAX_BYTES = 224
    # Longest extension, in bytes, that is kept when a name is shortened.
    MAX_EXTENSION_BYTES = 16
    # What counts as the extension of a file name: a last segment of one to four letters and digits, at least
    # one of them a letter (+.zip+, +.7z+, +.epub+). The end of a title like +Vol. 1+, +ch.12+ or +Dr.Stone+ is
    # not one.
    EXTENSION = /\.(?=\d*[[:alpha:]])[[:alnum:]]{1,4}\z/
    private_constant :UNSAFE_CHARACTERS, :LEADING_DOTS, :MAX_BYTES, :MAX_EXTENSION_BYTES, :EXTENSION

    # Makes a single, visible file name of at most 224 bytes out of a name suggested by the remote server:
    # surrounding blanks are removed, invalid bytes (the name is read as UTF-8, whatever encoding it is tagged
    # with), path separators, control and format characters are replaced with an underscore, leading dots are
    # replaced with one underscore, and a name that is too long is shortened, keeping its extension.
    # @param name [String] The file name suggested by the remote server.
    # @return [String] The safe name; empty when +name+ is empty or blank.
    sig { params(name: String).returns(String) }
    def self.sanitize(name)
      # The blanks around the name are those of Unicode (the no-break space, the ideographic space), not only
      # the ASCII ones. Each end is trimmed from the start of the (reversed) string: a pattern that looks for
      # blanks before the end would take quadratic time on a long run of blanks.
      leading_blanks = /\A[[:space:]]+/
      text = name.dup.force_encoding(Encoding::UTF_8).scrub('_').reverse.sub(leading_blanks, '').reverse
      text = text.sub(leading_blanks, '')
      shorten(text.gsub(UNSAFE_CHARACTERS, '_').sub(LEADING_DOTS, '_'))
    end

    # The name to save a download as (see candidates).
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The downloaded stream.
    # @param page_filename [String] The name of the file shown on the page.
    # @return [String] The (sanitized) file name.
    sig { params(io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO), page_filename: String).returns(String) }
    def self.for_download(io, page_filename)
      candidates(io, page_filename).fetch(0)
    end

    # The names a download can be found under in the destination. The first one is the name to save it as: the
    # name shown on the page, with the extension of the name the server sent when the page shows none; else the
    # name the server sent; else a name made from the current UTC time (LT-REQ-005). The name the server sent
    # follows, when it is another one: earlier versions saved the file under it.
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The downloaded stream.
    # @param page_filename [String] The name of the file shown on the page.
    # @return [Array<String>] The (sanitized) file names, at least one.
    sig do
      params(io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO), page_filename: String).returns(T::Array[String])
    end
    def self.candidates(io, page_filename)
      server_name = sanitize(server_filename(io))
      names = [with_extension(sanitize(page_filename), server_name), server_name].uniq
      names.delete('')
      # Seconds since the Unix epoch, which counts from 1970-01-01 00:00 UTC whatever the local time zone.
      names.empty? ? ["leechtop_#{Time.now.strftime('%s')}.bin"] : names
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

    # Gives a name without an extension the extension of another name.
    # @param name [String] The (sanitized) name; it is returned as it is when it is empty or has an extension.
    # @param other [String] The (sanitized) name to take the extension from, if it has one.
    # @return [String] The name, at most MAX_BYTES bytes long.
    sig { params(name: String, other: String).returns(String) }
    def self.with_extension(name, other)
      name.empty? || name.match?(EXTENSION) ? name : shorten("#{name}#{other[EXTENSION]}")
    end

    private_class_method :server_filename, :shorten, :with_extension
  end
end
