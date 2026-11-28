# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'fileutils'
require 'securerandom'
require 'sorbet-runtime'

module LeechtopDownloader
  # The file a download is written to until it is complete: +<name>.<8 random hexadecimal digits>.leechtop-part+
  # in the destination directory. Every download has a partial file of its own, so that two runs into one
  # directory (two accounts, two machines on a network share) never write to the same file.
  module PartialFile
    extend T::Sig

    # Suffix of a partial file.
    SUFFIX = '.leechtop-part'
    # The name of a partial file.
    NAME = /\.\h{8}\.leechtop-part\z/
    # A partial file is created, never reused: opening it fails when anything has its name, a symbolic link
    # included (the exclusive creation of +x+ never follows one).
    MODE = 'wbx'
    # Seconds after its last write from which a partial file counts as left behind: a day. A download in
    # progress (of this run or of another one into the same directory) writes far more often: a read that stays
    # empty for 60 seconds ends it.
    STALE_AFTER = 86_400
    private_constant :SUFFIX, :NAME, :MODE, :STALE_AFTER

    # Creates the partial file of a download, hands it to the block, and removes it afterwards: by then a
    # complete file has its final name as well, and anything else must not stay.
    # @param directory [String] The destination directory.
    # @param name [String] The (sanitized) name the file is saved as.
    # @yieldparam file [File] The partial file, open for writing.
    # @return [Object] What the block returns.
    # @raise [Errno::EEXIST] when something has the name of the partial file already; it is left alone.
    sig do
      type_parameters(:U)
        .params(directory: String, name: String, blk: T.proc.params(file: File).returns(T.type_parameter(:U)))
        .returns(T.type_parameter(:U))
    end
    def self.create(directory, name, &blk)
      path = File.join(directory, "#{name}.#{SecureRandom.hex(4)}#{SUFFIX}")
      File.open(path, MODE) do |file|
        yield(file)
      ensure
        FileUtils.rm_f(path)
      end
    end

    # The name to save a file as: the name itself, unless it ends like a partial file. An underscore is appended
    # then, so that a download is never mistaken for a leftover.
    # @param name [String] The (sanitized) file name.
    # @return [String] The file name.
    sig { params(name: String).returns(String) }
    def self.final_name(name)
      name.end_with?(SUFFIX) ? "#{name}_" : name
    end

    # Removes the partial files that a killed run left behind in a directory: regular files named like a partial
    # file that were last written more than a day ago. Anything else (a symbolic link, a directory, a newer
    # file) is left alone, and so is a file that cannot be removed.
    # @param directory [String] The destination directory.
    sig { params(directory: String).void }
    def self.remove_stale(directory)
      Dir.each_child(directory) do |entry|
        remove_if_stale(File.join(directory, entry)) if entry.match?(NAME)
      end
    end

    # Removes a partial file when it is a regular file that was left behind (see remove_stale).
    # @param path [String] The path of the partial file.
    sig { params(path: String).void }
    def self.remove_if_stale(path)
      status = File.lstat(path)
      File.unlink(path) if status.file? && status.mtime < Time.now - STALE_AFTER
    rescue SystemCallError
      # Another run removed it first, or it belongs to someone else: left alone.
      nil
    end

    private_class_method :remove_if_stale
  end
end
