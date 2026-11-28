# typed: false
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'open3'
require 'spec_helper'

RSpec.describe(LeechtopDownloader::CLI) do
  let(:url) { 'https://leechtop.com/example' }

  describe '.exit_on_failure?' do
    it 'returns true to ensure Thor exits with an error status on failure' do
      expect(described_class.exit_on_failure?).to(be(true))
    end
  end

  describe '#download' do
    before { stub_download(url, 'file data', filename: 'example.bin') }

    it 'LT-REQ-001: exits with an error if no URLs are provided', :aggregate_failures do
      expect { described_class.new.download }
        .to(output("Error: You must provide at least one URL or file path.\n").to_stdout
        .and(raise_error(SystemExit) { |error| expect(error.status).to(eq(1)) }))
    end

    it 'LT-REQ-002: downloads into the current directory by default', :aggregate_failures do
      expect { described_class.start(['download', url]) }
        .to(output(/Successfully downloaded example.bin/).to_stdout)
      expect(File.read('example.bin')).to(eq('file data'))
    end

    it 'uses the defaults when it is created without options' do
      File.write('example.bin', 'old')
      expect { described_class.new.download(url) }
        .to(output(/already exists. Skipping/).to_stdout)
    end

    it 'downloads into the --destination directory', :aggregate_failures do
      expect { described_class.start(['download', url, '--destination', 'out']) }
        .to(output.to_stdout)
      expect(Dir.children('out')).to(eq(['example.bin']))
    end

    it 'skips existing files by default' do
      File.write('example.bin', 'old')
      expect { described_class.start(['download', url]) }
        .to(output(/already exists. Skipping/).to_stdout)
    end

    it 'downloads existing files again with --no-skip-existing' do
      File.write('example.bin', 'old')
      expect { described_class.start(['download', url, '--no-skip-existing']) }
        .to(output(/Successfully downloaded example_1.bin/).to_stdout)
    end

    it 'limits the size of a file to 20 GB (20000 MB) by default (BUG-LT-018)', :aggregate_failures do
      allow(LeechtopDownloader::Downloader).to(receive(:new).and_call_original)
      expect { described_class.start(['download', url]) }
        .to(output.to_stdout)
      expect(LeechtopDownloader::Downloader)
        .to(have_received(:new).with(skip_existing: true, destination: '.', max_size: 20_000_000_000))
    end

    it 'uses the default size limit when it is created without options', :aggregate_failures do
      allow(LeechtopDownloader::Downloader).to(receive(:new).and_call_original)
      expect { described_class.new.download(url) }
        .to(output.to_stdout)
      expect(LeechtopDownloader::Downloader)
        .to(have_received(:new).with(skip_existing: true, destination: '.', max_size: 20_000_000_000))
    end

    it 'refuses a file larger than --max-size megabytes, and fails', :aggregate_failures do
      result = nil
      expect { result = described_class.start(['download', url, '--max-size', '0.000008']) }
        .to(output(/^Error downloading #{url}: The file is larger than the size limit of 8 bytes/).to_stdout)
      expect([result, Dir.children('.')]).to(eq([false, []]))
    end

    it 'downloads a file of up to --max-size megabytes' do
      expect { described_class.start(['download', url, '--max-size=0.000009']) }
        .to(output(/Successfully downloaded example.bin \(9 bytes\)/).to_stdout)
    end

    it 'passes --max-size to the downloader in bytes', :aggregate_failures do
      allow(LeechtopDownloader::Downloader).to(receive(:new).and_call_original)
      expect { described_class.start(['download', url, '--max-size', '500']) }
        .to(output.to_stdout)
      expect(LeechtopDownloader::Downloader)
        .to(have_received(:new).with(skip_existing: true, destination: '.', max_size: 500_000_000))
    end

    it 'does not limit the size with --max-size 0', :aggregate_failures do
      allow(LeechtopDownloader::Downloader).to(receive(:new).and_call_original)
      expect { described_class.start(['download', url, '--max-size', '0']) }
        .to(output(/Successfully downloaded example.bin/).to_stdout)
      expect(LeechtopDownloader::Downloader)
        .to(have_received(:new).with(skip_existing: true, destination: '.', max_size: nil))
    end

    it 'rejects a negative --max-size, without requesting anything', :aggregate_failures do
      expect { described_class.start(['download', url, '--max-size', '-1']) }
        .to(output("Error: --max-size must be 0 (no limit) or a positive number of megabytes.\n").to_stdout
        .and(raise_error(SystemExit) { |error| expect(error.status).to(eq(1)) }))
      expect(a_request(:get, url)).not_to(have_been_made)
    end

    it 'rejects a --max-size of less than one byte instead of refusing every file', :aggregate_failures do
      expect { described_class.start(['download', url, '--max-size', '0.0000001']) }
        .to(output("Error: --max-size must be 0 (no limit) or a positive number of megabytes.\n").to_stdout
        .and(raise_error(SystemExit) { |error| expect(error.status).to(eq(1)) }))
      expect(a_request(:get, url)).not_to(have_been_made)
    end

    it 'accepts a --max-size of one byte', :aggregate_failures do
      allow(LeechtopDownloader::Downloader).to(receive(:new).and_call_original)
      expect { described_class.start(['download', url, '--max-size', '0.000001']) }
        .to(output(/The file is larger than the size limit of 1 bytes/).to_stdout)
      expect(LeechtopDownloader::Downloader)
        .to(have_received(:new).with(skip_existing: true, destination: '.', max_size: 1))
    end

    it 'documents --max-size in the help of the command' do
      expect { described_class.start(%w[help download]) }
        .to(output(/\[--max-size=N\] +# Largest size of a downloaded file, in megabytes \(0: no limit\)/).to_stdout)
    end

    it 'processes every argument, including text files of links' do
      File.write('links.txt', "#{url}\n")
      expect { described_class.start(['download', 'links.txt', url]) }
        .to(output(/example.bin \(9 bytes\).*already exists. Skipping/m).to_stdout)
    end

    it 'returns true when every download succeeded', :aggregate_failures do
      result = nil
      expect { result = described_class.new.download(url) }
        .to(output.to_stdout)
      expect(result).to(be(true))
    end

    it 'returns false when a download failed, after processing the other arguments', :aggregate_failures do
      result = nil
      expect { result = described_class.new.download('links.tx', url) }
        .to(output(/\AError: links.tx is neither an existing file nor an http\(s\) URL.\n.*Successfully/m).to_stdout)
      expect(result).to(be(false))
    end

    context 'when the destination is an existing file (regression)' do
      before { File.write('out', 'a file, not a directory') }

      it 'reports it once and exits with status 1, without requesting anything', :aggregate_failures do
        expect { described_class.start(['download', url, '--destination', 'out']) }
          .to(output(/\AError: File exists .*out\n\z/).to_stdout
          .and(raise_error(SystemExit) { |error| expect(error.status).to(eq(1)) }))
        expect(a_request(:get, url)).not_to(have_been_made)
      end
    end

    context 'when the lock file cannot be opened (regression)' do
      before do
        File.symlink(File.expand_path('target.txt'), LeechtopDownloader::AppLock.path)
      end

      it 'reports it and exits with status 1 instead of following the link', :aggregate_failures do
        expect { described_class.start(['download', url]) }
          .to(output(/\AError: Too many levels of symbolic links/).to_stdout
          .and(raise_error(SystemExit) { |error| expect(error.status).to(eq(1)) }))
        expect(Dir.children('.')).to(be_empty)
      end
    end

    context 'when another instance is already running' do
      # The lock file of the other instance, opened once the state directory of the example is in place.
      let(:other_instance) { File.open(LeechtopDownloader::AppLock.path, File::RDWR | File::CREAT) }

      before { other_instance.flock(File::LOCK_EX) }

      after { other_instance.close }

      it 'LT-REQ-007: exits with an error' do
        refusal = output(/Another instance of leechtop downloader is already running/).to_stdout
        expect { described_class.start(['download', url]) }
          .to(refusal.and(raise_error(SystemExit)))
      end
    end
  end

  describe '.run' do
    before { stub_download(url, 'file data', filename: 'example.bin') }

    it 'returns normally when every download succeeded' do
      expect { described_class.run(['download', url]) }
        .to(output(/Successfully downloaded example.bin/).to_stdout)
    end

    it 'returns normally for a command that downloads nothing' do
      expect { described_class.run(%w[help download]) }
        .to(output(/\AUsage:/).to_stdout)
    end

    it 'exits with status 1 when a download failed (regression)', :aggregate_failures do
      stub_page(url, 'gone', status: 404)
      expect { described_class.run(['download', url]) }
        .to(output(/HTTP 404/).to_stdout
        .and(raise_error(SystemExit) { |error| expect(error.status).to(eq(1)) }))
    end
  end

  describe 'the leechtop executable' do
    let(:root)       { File.expand_path('../..', __dir__)                                                }
    let(:executable) { [RbConfig.ruby, '-I', File.join(root, 'lib'), File.join(root, 'exe', 'leechtop')] }

    it 'LT-REQ-001: runs the CLI without printing any warning' do
      stdout, stderr, status = Open3.capture3(*executable, 'help', 'download')
      expect([stdout.lines.first, stderr, status.success?]).to(eq(["Usage:\n", '', true]))
    end

    it 'exits with status 1 when a download failed (no request is made for an invalid URL)' do
      stdout, stderr, status =
        Open3.capture3({ 'XDG_STATE_HOME' => File.expand_path('state') }, *executable, 'download', 'not a url')
      expect([stdout, stderr, status.exitstatus])
        .to(eq(["Error: not a url is neither an existing file nor an http(s) URL.\n", '', 1]))
    end

    it 'does not load the .env file of the current directory (regression)' do
      File.write('.env', "LEECHTOP_SPEC_DOTENV=loaded\n")
      script = "require 'leechtop_downloader'; print(ENV.fetch('LEECHTOP_SPEC_DOTENV', 'not loaded'))"
      stdout, = Open3.capture3(RbConfig.ruby, '-I', File.join(root, 'lib'), '-e', script)
      expect(stdout).to(eq('not loaded'))
    end
  end
end
