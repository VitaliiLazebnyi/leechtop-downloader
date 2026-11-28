# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'sorbet-runtime'
require 'thor'

require_relative 'size_limit'

module LeechtopDownloader
  # CLI is the Thor application for handling commands.
  class CLI < Thor
    extend T::Sig

    # Ensure Thor exits with an error status on failure.
    # @return [Boolean] true
    sig { returns(T::Boolean) }
    def self.exit_on_failure?
      true
    end

    # Runs the CLI like +start+ and exits with status 1 when a download failed, so that scripts can tell.
    # @param arguments [Array<String>] The command-line arguments.
    sig { params(arguments: T::Array[String]).void }
    def self.run(arguments)
      exit(1) if start(arguments).equal?(false)
    end

    method_option :skip_existing, type: :boolean, default: true, desc: 'Skip downloading already existing files'
    method_option :destination, type: :string, default: '.', desc: 'Destination folder for downloaded files'
    method_option :max_size,
      type: :numeric,
      default: SizeLimit::DEFAULT_MEGABYTES,
      desc: 'Largest size of a downloaded file, in megabytes (0: no limit)'
    desc 'download URL_OR_FILE...', 'Download one or more URLs (or a text file with links) from leechtop.com'
    # LT-REQ-001, LT-REQ-002
    # Main entry point to download files.
    # @param urls [Array<String>] The URLs or file paths to download from.
    # @return [Boolean] true when nothing failed, false when at least one URL could not be downloaded.
    sig { params(urls: String).returns(T::Boolean) }
    def download(*urls)
      fail_with('You must provide at least one URL or file path.') if urls.empty?
      all_downloaded?(urls)
    rescue SystemCallError => error
      # The destination or the lock file cannot be created: nothing can be downloaded.
      fail_with(error.message)
    end

    private

    # Downloads every argument into the destination, one instance of the application at a time.
    # @param urls [Array<String>] The URLs or file paths to download from.
    # @return [Boolean] true when nothing failed.
    # @raise [SystemCallError] when the destination or the lock file cannot be created.
    sig { params(urls: T::Array[String]).returns(T::Boolean) }
    def all_downloaded?(urls)
      downloader = Downloader.new(
        skip_existing: options.fetch(:skip_existing, true),
        destination: options.fetch(:destination, '.'),
        max_size: max_size
      )
      AppLock.hold { downloader.process_all(urls) }
      downloader.failures.zero?
    end

    # The size limit of the --max-size option (megabytes), which exits with status 1 when it is negative or
    # less than one byte (a limit of 0 bytes would refuse every file).
    # @return [Integer, nil] The limit in bytes; nil for no limit.
    sig { returns(T.nilable(Integer)) }
    def max_size
      bytes = SizeLimit.megabytes_to_bytes(options.fetch(:max_size, SizeLimit::DEFAULT_MEGABYTES))
      fail_with('--max-size must be 0 (no limit) or a positive number of megabytes.') if bytes && bytes < 1
      bytes
    end

    # Prints an error that keeps the command from downloading anything, and exits with status 1.
    # @param message [String] What went wrong.
    sig { params(message: String).returns(T.noreturn) }
    def fail_with(message)
      puts("Error: #{message}")
      exit(1)
    end
  end
end
