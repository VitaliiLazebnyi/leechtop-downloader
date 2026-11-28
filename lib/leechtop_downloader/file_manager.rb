# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'fileutils'
require 'sorbet-runtime'

module LeechtopDownloader
  # FileManager handles the physical saving of files using Metric/UTC standards.
  class FileManager
    extend T::Sig

    # Size of the chunks the stream is copied in: 8 kB, a metric unit as LT-REQ-004 requires (the previous
    # 8192 bytes were 8 KiB, a binary one).
    CHUNK_SIZE = 8_000
    # Suffix of the file a download is written to until it is complete.
    PARTIAL_SUFFIX = '.leechtop-part'
    # What is done with the number of bytes received so far when the caller gives no block: nothing.
    UNCHECKED = T.let(->(_size) {}, T.proc.params(size: Integer).void)
    private_constant :CHUNK_SIZE, :PARTIAL_SUFFIX, :UNCHECKED

    # LT-REQ-003, LT-REQ-004, LT-REQ-005, LT-REQ-006, BUG-LT-001
    # Saves an IO stream to the specified destination directory. The data is written to a partial file
    # (+<name>.leechtop-part+) that is renamed once it is complete, and removed when the copy fails or is
    # interrupted: a file under its final name is always a complete download. The stream is copied chunk by
    # chunk, so a download is never held in memory (BUG-LT-018).
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The stream to read from.
    # @param filename [String] The name of the file to save.
    # @param destination [String] The directory where the file will be saved.
    # @yieldparam size [Integer] The number of bytes received so far, before each chunk is written (the chunk
    #   included). An error raised by the block stops the copy; the chunk is not written.
    # @return [Array<Integer, String>] The number of bytes written and the final resolved filename.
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
      name = Filename.sanitize(filename)
      partial = File.join(destination, "#{name}#{PARTIAL_SUFFIX}")
      begin
        [write_stream(io, partial, &blk), publish(partial, name, destination)]
      ensure
        FileUtils.rm_f(partial)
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
      return original_filename unless File.exist?(File.join(directory, original_filename))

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
      counter += 1 while File.exist?(File.join(directory, "#{base}_#{counter}#{ext}"))
      "#{base}_#{counter}#{ext}"
    end

    # Writes chunks of data from an IO stream to a physical file and stamps it with the current UTC time.
    # @param io [IO, StringIO, Tempfile, Down::ChunkedIO] The stream to read from.
    # @param filepath [String] The full path to the destination file.
    # @yieldparam size [Integer] The number of bytes received so far, before each chunk is written (see
    #   save_stream).
    # @return [Integer] The total number of bytes written.
    sig do
      params(
        io: T.any(IO, StringIO, Tempfile, Down::ChunkedIO),
        filepath: String,
        blk: T.nilable(T.proc.params(size: Integer).void)
      ).returns(Integer)
    end
    def self.write_stream(io, filepath, &blk)
      blk ||= UNCHECKED
      bytes_written = File.open(filepath, 'wb') { |file| copy_chunks(io, file, &blk) }
      stamp(filepath)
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

    # Gives a complete partial file its final name, which is chosen now so that it is still free.
    # @param partial [String] The path of the partial file.
    # @param name [String] The requested file name.
    # @param directory [String] The destination directory.
    # @return [String] The name the file was saved as.
    sig { params(partial: String, name: String, directory: String).returns(String) }
    def self.publish(partial, name, directory)
      resolved_filename = resolve_filename(name, directory)
      File.rename(partial, File.join(directory, resolved_filename))
      resolved_filename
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
    private_class_method :stamp, :publish, :copy_chunks
  end
end
