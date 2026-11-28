# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'fileutils'
require 'sorbet-runtime'

module LeechtopDownloader
  # Lets only one instance of the downloader run at a time for a user of this machine (LT-REQ-007).
  #
  # The lock is a file in a directory that belongs to the user (the XDG state directory), never in the shared
  # temporary directory: there, another user could create the file first, or plant a symbolic link under its
  # name.
  module AppLock
    extend T::Sig

    # The lock file, relative to the state directory of the user.
    LOCK_FILE = T.let(File.join('leechtop_downloader', 'lock'), String)
    # The lock file is created when it is missing, never truncated, and never opened through a symbolic link.
    OPEN_FLAGS = T.let(File::RDWR | File::CREAT | File::NOFOLLOW, Integer)
    # Only the user may enter the directory of the lock file.
    DIRECTORY_MODE = 0o700
    # Only the user may read or write the lock file.
    FILE_MODE = 0o600
    # An exclusive lock, requested without waiting for it.
    LOCK_WITHOUT_WAITING = T.let(File::LOCK_EX | File::LOCK_NB, Integer)
    private_constant :LOCK_FILE, :OPEN_FLAGS, :DIRECTORY_MODE, :FILE_MODE, :LOCK_WITHOUT_WAITING

    # Runs the block while holding the application-wide lock, or exits with status 1 when another instance
    # holds it.
    # @yield The block to execute once the lock is acquired.
    # @raise [SystemCallError] when the lock file cannot be created or opened.
    sig { params(blk: T.proc.void).void }
    def self.hold(&blk)
      File.open(path, OPEN_FLAGS, FILE_MODE) do |file|
        unless file.flock(LOCK_WITHOUT_WAITING)
          puts('Error: Another instance of leechtop downloader is already running.')
          exit(1)
        end

        yield
      end
    end

    # The lock file, in a directory only the user can enter (created when it is missing).
    # @return [String] The path of the lock file.
    sig { returns(String) }
    def self.path
      lock_file = File.join(state_home, LOCK_FILE)
      FileUtils.mkdir_p(File.dirname(lock_file), mode: DIRECTORY_MODE)
      lock_file
    end

    # The directory for the state files of the user: +XDG_STATE_HOME+ when it is set to an absolute path (the
    # XDG Base Directory Specification ignores relative ones), else +~/.local/state+.
    # @return [String] The path of the directory.
    sig { returns(String) }
    def self.state_home
      configured = ENV.fetch('XDG_STATE_HOME', '')
      configured.start_with?(File::SEPARATOR) ? configured : File.join(Dir.home, '.local', 'state')
    end

    private_class_method :state_home
  end
end
