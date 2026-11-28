# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'down'
require 'sorbet-runtime'

module LeechtopDownloader
  # The largest size a downloaded file may have (LT-REQ-009, BUG-LT-018), so that a broken or hostile server
  # cannot fill the disk. A download is checked twice: against the size the server announces, before anything
  # is read, and against the bytes that were really received, while the file is written (a server may announce
  # no size, or a wrong one).
  class SizeLimit < T::Struct
    extend T::Sig

    # Raised for a file that is larger than the limit.
    class Exceeded < Error; end

    # The bytes of a megabyte: a metric unit (LT-REQ-004), not the 1,048,576 bytes of a mebibyte.
    MEGABYTE = 1_000_000
    # The default limit in megabytes: 20 GB. The tool downloads the archives of manga chapters and volumes,
    # which are tens to hundreds of megabytes each; even the bundle of a whole series is a few gigabytes. 20 GB
    # is far above any of them, and still stops a download that never ends long before it fills a disk.
    DEFAULT_MEGABYTES = 20_000
    # The default limit in bytes.
    DEFAULT_BYTES = T.let(DEFAULT_MEGABYTES * MEGABYTE, Integer)
    private_constant :MEGABYTE
    public_constant :DEFAULT_MEGABYTES, :DEFAULT_BYTES

    # @return [Integer, nil] The largest number of bytes a file may have; nil when there is no limit.
    const :bytes, T.nilable(Integer)

    # The number of bytes of a limit given in megabytes.
    # @param megabytes [Numeric] The limit in megabytes; 0 for no limit.
    # @return [Integer, nil] The limit in (whole) bytes; nil for no limit.
    sig { params(megabytes: Numeric).returns(T.nilable(Integer)) }
    def self.megabytes_to_bytes(megabytes)
      Integer(megabytes * MEGABYTE) if megabytes.nonzero?
    end

    # Checks the size the server announces for a download (its Content-Length), before the file is read.
    # @param stream [IO, StringIO, Tempfile, Down::ChunkedIO] The opened download. Any other stream, and a
    #   download without an announced size, is accepted.
    # @raise [Exceeded] when the announced size is larger than the limit.
    sig { params(stream: T.any(IO, StringIO, Tempfile, Down::ChunkedIO)).void }
    def check_announced(stream)
      return unless stream.is_a?(Down::ChunkedIO)

      size = stream.size
      return unless size && exceeded_by?(size)

      raise(Exceeded, "The server announces a file of #{size} bytes, more than the #{self} (see --max-size).")
    end

    # Checks the bytes received so far, while the file is written.
    # @param size [Integer] The number of bytes received so far.
    # @raise [Exceeded] when more bytes than the limit were received.
    sig { params(size: Integer).void }
    def check_received(size)
      return unless exceeded_by?(size)

      raise(Exceeded, "The file is larger than the #{self} (see --max-size); the download was stopped.")
    end

    # The limit, as error messages name it.
    # @return [String]
    sig { returns(String) }
    def to_s
      "size limit of #{bytes} bytes"
    end

    private

    # Whether a size is over the limit.
    # @param size [Integer] A number of bytes.
    # @return [Boolean] true when there is a limit and +size+ is larger.
    sig { params(size: Integer).returns(T::Boolean) }
    def exceeded_by?(size)
      # Without a limit the size is compared with itself, which it never exceeds.
      size > (bytes || size)
    end
  end
end
