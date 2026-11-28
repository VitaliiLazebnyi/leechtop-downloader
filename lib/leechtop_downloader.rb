# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'down'
require 'sorbet-runtime'
require 'stringio'
require 'tempfile'

# The main module for the LeechtopDownloader application.
module LeechtopDownloader
  # Standard Error class for the application.
  class Error < StandardError; end
end

require_relative 'leechtop_downloader/app_lock'
require_relative 'leechtop_downloader/cli'
require_relative 'leechtop_downloader/client'
require_relative 'leechtop_downloader/downloader'
require_relative 'leechtop_downloader/file_manager'
require_relative 'leechtop_downloader/filename'
require_relative 'leechtop_downloader/links'
require_relative 'leechtop_downloader/partial_file'
require_relative 'leechtop_downloader/size_limit'
require_relative 'leechtop_downloader/version'
