# typed: false
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(LeechtopDownloader::AppLock) do
  let(:lock_path) { |example| File.join(example.metadata.fetch(:state_home), 'leechtop_downloader', 'lock') }

  describe '.path' do
    it 'is a file in the state directory of the user (XDG_STATE_HOME), not in the shared temporary directory' do
      expect(described_class.path).to(eq(lock_path))
    end

    it 'creates its directory for the user only', :aggregate_failures do
      described_class.path
      expect(File.stat(File.dirname(lock_path)).mode & 0o777).to(eq(0o700))
      expect(File).not_to(exist(lock_path))
    end

    context 'when XDG_STATE_HOME is not set' do
      before do
        allow(ENV).to(receive(:fetch).with('XDG_STATE_HOME', '').and_return(''))
        allow(Dir).to(receive(:home).and_return(File.join(Dir.pwd, 'home')))
      end

      it 'uses ~/.local/state' do
        expect(described_class.path)
          .to(eq(File.join(Dir.pwd, 'home', '.local', 'state', 'leechtop_downloader', 'lock')))
      end
    end

    context 'when XDG_STATE_HOME is a relative path' do
      before do
        allow(ENV).to(receive(:fetch).with('XDG_STATE_HOME', '').and_return('relative/state'))
        allow(Dir).to(receive(:home).and_return(File.join(Dir.pwd, 'home')))
      end

      it 'ignores it, as the XDG specification requires', :aggregate_failures do
        expect(described_class.path).to(start_with(File.join(Dir.pwd, 'home', '.local', 'state')))
        expect(Dir.children('.')).to(eq(['home']))
      end
    end
  end

  describe '.hold' do
    it 'runs the block while holding the lock file' do
      expect { |block| described_class.hold(&block) }
        .to(yield_control.once)
    end

    it 'holds an exclusive lock on the lock file while the block runs' do
      described_class.hold do
        expect(File.open(lock_path, 'r') { |file| file.flock(File::LOCK_EX | File::LOCK_NB) }).to(be(false))
      end
    end

    it 'opens the lock file with File.open, without truncating it or following a symbolic link' do
      allow(File).to(receive(:open).and_call_original)
      described_class.hold { nil }
      expect(File).to(have_received(:open).with(lock_path, File::RDWR | File::CREAT | File::NOFOLLOW, 0o600))
    end

    it 'creates the lock file readable and writable by the user only' do
      described_class.hold { nil }
      expect(File.stat(lock_path).mode & 0o777).to(eq(0o600))
    end

    it 'closes the lock file after the block' do
      described_class.hold { nil }
      open_locks = ObjectSpace.each_object(File).select { |file| !file.closed? && file.path == lock_path }
      expect(open_locks).to(be_empty)
    end

    it 'releases the lock after the block' do
      described_class.hold { nil }
      expect(File.open(lock_path, 'r') { |file| file.flock(File::LOCK_EX | File::LOCK_NB) }).to(eq(0))
    end

    it 'never truncates an existing lock file (regression)' do
      FileUtils.mkdir_p(File.dirname(lock_path))
      File.write(lock_path, 'kept')
      described_class.hold { nil }
      expect(File.read(lock_path)).to(eq('kept'))
    end

    context 'when the lock file is a symbolic link (regression)' do
      before do
        File.write('target.txt', 'precious data')
        FileUtils.mkdir_p(File.dirname(lock_path))
        File.symlink(File.expand_path('target.txt'), lock_path)
      end

      it 'refuses to open it and leaves the target of the link untouched', :aggregate_failures do
        expect { described_class.hold { raise(StandardError, 'must not run') } }
          .to(raise_error(Errno::ELOOP))
        expect(File.read('target.txt')).to(eq('precious data'))
      end
    end

    context 'when another instance holds the lock (LT-REQ-007)' do
      # The lock file of the other instance, opened once the state directory of the example is in place.
      let(:other_instance) { File.open(described_class.path, File::RDWR | File::CREAT) }

      before { other_instance.flock(File::LOCK_EX) }

      after { other_instance.close }

      it 'exits with status 1 and an error message, without running the block', :aggregate_failures do
        expect { described_class.hold { raise(StandardError, 'must not run') } }
          .to(output("Error: Another instance of leechtop downloader is already running.\n").to_stdout
          .and(raise_error(SystemExit) { |error| expect(error.status).to(eq(1)) }))
      end
    end
  end
end
