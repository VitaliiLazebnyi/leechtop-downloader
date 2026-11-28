# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'down'
require 'fileutils'
require 'sorbet-runtime'

require_relative 'client/download_error'
require_relative 'partial_file'

module LeechtopDownloader
  # FileManager handles the physical saving of files using Metric/UTC standards.
  class FileManager
    extend T::Sig

    # Size of the chunks the stream is copied in: 8 kB, a metric unit as LT-REQ-004 requires (the previous
    # 8192 bytes were 8 KiB, a binary one).
    CHUNK_SIZE = 8_000
    # What is done with the number of bytes received so far when the caller gives no block: nothing.
    UNCHECKED = T.let(->(_size) {}, T.proc.params(size: Integer).void)
    private_constant :CHUNK_SIZE, :UNCHECKED

    # LT-REQ-003, LT-REQ-004, LT-REQ-005, LT-REQ-006, BUG-LT-001
    # Saves an IO stream to the specified destination directory. The data is written to a partial file of its
    # own (see PartialFile; it is created, so that nothing that exists is ever written to)
    # which gets the final name once it is complete, and is removed when the copy fails, is cut short or is
    # interrupted: a file under its final name is always a complete download. The final name is given without
    # replacing anything (LT-REQ-006). The stream is copied chunk by chunk, so a download is never held in
    # memory (BUG-LT-018).
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The stream to read from.
    # @param filename [String] The name of the file to save.
    # @param destination [String] The directory where the file will be saved.
    # @yieldparam size [Integer] The number of bytes received so far, before each chunk is written (the chunk
    #   included). An error raised by the block stops the copy; the chunk is not written.
    # @return [Array<Integer, String>] The number of bytes written and the final resolved filename.
    # @raise [Client::DownloadError] when the server announced more or fewer bytes than it sent.
    sig do
      params(
        io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO),
        filename: String,
        destination: String,
        blk: T.nilable(T.proc.params(size: Integer).void)
      ).returns([Integer, String])
    end
    def self.save_stream(io, filename, destination = '.', &blk)
      FileUtils.mkdir_p(destination)
      name = PartialFile.final_name(Filename.sanitize(filename))
      PartialFile.create(destination, name) do |file|
        [write_stream(io, file, &blk), publish(file.path, name, destination)]
      end
    end

    # Closes a downloaded stream, which ends the request of an opened download; a temporary file is deleted
    # right away instead of leaving that to the garbage collector.
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The downloaded stream.
    sig { params(io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO)).void }
    def self.discard(io)
      io.is_a?(Tempfile) ? io.close! : io.close
    end

    # Resolves a unique filename within the specified directory, warning when the name is taken (LT-REQ-006).
    # @param original_filename [String] The original requested filename.
    # @param directory [String] The destination directory.
    # @return [String] A unique filename string.
    sig { params(original_filename: String, directory: String).returns(String) }
    def self.resolve_filename(original_filename, directory)
      return original_filename unless taken?(File.join(directory, original_filename))

      unique_filename = find_unique_filename(original_filename, directory)
      puts("Warning: File '#{original_filename}' already exists. Saving as '#{unique_filename}'")
      unique_filename
    end

    # Finds the first free filename made by appending an incremental counter to the base name.
    # @param original_filename [String] The filename that is already taken.
    # @param directory [String] The directory to check for existence.
    # @return [String] A unique filename string.
    sig { params(original_filename: String, directory: String).returns(String) }
    def self.find_unique_filename(original_filename, directory)
      ext = File.extname(original_filename)
      base = File.basename(original_filename, ext)
      counter = 1
      counter += 1 while taken?(File.join(directory, "#{base}_#{counter}#{ext}"))
      "#{base}_#{counter}#{ext}"
    end

    # Writes chunks of data from an IO stream to the partial file, closes it and stamps it with the current UTC
    # time.
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The stream to read from.
    # @param file [File] The partial file, open for writing.
    # @yieldparam size [Integer] The number of bytes received so far, before each chunk is written (see
    #   save_stream).
    # @return [Integer] The total number of bytes written.
    # @raise [Client::DownloadError] when the server announced more or fewer bytes than it sent.
    sig do
      params(
        io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO),
        file: File,
        blk: T.nilable(T.proc.params(size: Integer).void)
      ).returns(Integer)
    end
    def self.write_stream(io, file, &blk)
      blk ||= UNCHECKED
      bytes_written = verify_complete(copy_chunks(io, file, &blk), io)
      file.close
      stamp(file.path)
      bytes_written
    end

    # LT-REQ-005: enforce UTC timestamps on the generated file.
    # A file time is an instant (seconds since the epoch, which counts in UTC), so the local zone of the
    # Time object does not matter.
    # @param filepath [String] The full path to the file.
    sig { params(filepath: String).void }
    def self.stamp(filepath)
      now = Time.now
      File.utime(now, now, filepath)
    end

    # Whether a path is in use: by a file, a directory, or a symbolic link (even one that leads nowhere).
    # @param path [String] The path.
    # @return [Boolean]
    sig { params(path: String).returns(T::Boolean) }
    def self.taken?(path)
      File.symlink?(path) || File.exist?(path)
    end

    # Fails when a download ended before, or after, the number of bytes its server announced: Net::HTTP reports
    # a connection that is closed early as the regular end of the file. A stream without an announced size
    # (any stream that Down did not open, a compressed or a chunked response) is accepted.
    # @param bytes_written [Integer] The number of bytes that were received.
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The stream that was copied.
    # @return [Integer] The number of bytes that were received.
    # @raise [Client::DownloadError] when the sizes differ.
    sig { params(bytes_written: Integer, io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO)).returns(Integer) }
    def self.verify_complete(bytes_written, io)
      announced = io.size if io.is_a?(Down::ChunkedIO)
      return bytes_written if [nil, bytes_written].include?(announced)

      raise(Client::DownloadError, "The download is incomplete: received #{bytes_written} of #{announced} bytes.")
    end

    # Gives a complete partial file its final name, which is chosen now so that it is still free; when another
    # file takes that name first, the next free one is chosen.
    # @param partial [String] The path of the partial file.
    # @param name [String] The requested file name.
    # @param directory [String] The destination directory.
    # @return [String] The name the file was saved as.
    sig { params(partial: String, name: String, directory: String).returns(String) }
    def self.publish(partial, name, directory)
      resolved_filename = resolve_filename(name, directory)
      claim(partial, File.join(directory, resolved_filename))
      resolved_filename
    rescue Errno::EEXIST
      retry
    end

    # Gives a partial file a final name without ever replacing a file: a hard link fails when the name is
    # taken, where a rename would overwrite. Only a file system without hard links gets a rename (the name was
    # free a moment ago).
    # @param partial [String] The path of the partial file.
    # @param target [String] The final path.
    # @raise [Errno::EEXIST] when the final path is taken.
    sig { params(partial: String, target: String).void }
    def self.claim(partial, target)
      File.link(partial, target)
    rescue Errno::EEXIST
      raise
    rescue SystemCallError
      File.rename(partial, target)
    end

    # Copies a stream into a file in chunks of CHUNK_SIZE bytes.
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The stream to read from.
    # @param file [File] The file to write to.
    # @yieldparam size [Integer] The number of bytes received so far, before each chunk is written.
    # @return [Integer] The total number of bytes written.
    sig do
      params(io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO), file: File, blk: T.proc.params(size: Integer).void)
        .returns(Integer)
    end
    def self.copy_chunks(io, file, &blk)
      bytes_written = 0
      while (chunk = io.read(CHUNK_SIZE))
        yield(bytes_written + chunk.bytesize)
        bytes_written += file.write(chunk)
      end
      bytes_written
    end
    private_class_method :stamp, :taken?, :verify_complete, :publish, :claim, :copy_chunks
  end
end
