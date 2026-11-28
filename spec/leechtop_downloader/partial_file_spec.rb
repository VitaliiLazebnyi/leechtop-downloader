# typed: false
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(LeechtopDownloader::PartialFile) do
  describe '.remove_stale' do
    let(:now)     { Time.now                                               }
    let(:partial) { File.join('downloads', 'a.zip.0badcafe.leechtop-part') }

    before { FileUtils.mkdir_p('downloads') }

    # Creates a file that was last written +age+ seconds ago.
    define_method(:left_behind) do |path, age|
      File.write(path, 'partial data')
      File.utime(now - age, now - age, path)
    end

    it 'removes a partial file that was last written more than a day ago' do
      left_behind(partial, 86_460)
      described_class.remove_stale('downloads')
      expect(Dir.children('downloads')).to(be_empty)
    end

    it 'keeps a partial file that was written within the last day: another run may be writing it' do
      left_behind(partial, 86_340)
      described_class.remove_stale('downloads')
      expect(Dir.children('downloads')).to(eq(['a.zip.0badcafe.leechtop-part']))
    end

    it 'keeps a partial file that was last written exactly a day ago' do
      left_behind(partial, 86_400)
      allow(Time).to(receive(:now).and_return(File.mtime(partial) + 86_400))
      described_class.remove_stale('downloads')
      expect(Dir.children('downloads')).to(eq(['a.zip.0badcafe.leechtop-part']))
    end

    it 'keeps every file that is not named like a partial file', :aggregate_failures do
      names = %w[a.zip a.zip.leechtop-part a.zip.0badcafe.leechtop-part_ a.zip.0badcaf.leechtop-part] +
              %w[a.zip.0badcafg.leechtop-part a.zip_0badcafe.leechtop-part a.zip.0badcafe_leechtop-part]
      names.each { |name| left_behind(File.join('downloads', name), 900_000) }
      described_class.remove_stale('downloads')
      expect(Dir.children('downloads')).to(match_array(names))
    end

    it 'leaves a symbolic link and its target alone', :aggregate_failures do
      left_behind('victim.txt', 900_000)
      File.symlink(File.expand_path('victim.txt'), partial)
      File.lutime(now - 900_000, now - 900_000, partial)
      described_class.remove_stale('downloads')
      expect([File.symlink?(partial), File.read('victim.txt')]).to(eq([true, 'partial data']))
    end

    it 'leaves a directory alone' do
      FileUtils.mkdir_p(partial)
      File.utime(now - 900_000, now - 900_000, partial)
      described_class.remove_stale('downloads')
      expect(File.directory?(partial)).to(be(true))
    end

    it 'does not fail for a file it cannot remove' do
      left_behind(partial, 900_000)
      allow(File).to(receive(:unlink).and_raise(Errno::EACCES))
      expect { described_class.remove_stale('downloads') }
        .not_to(raise_error)
    end
  end

  describe '.final_name' do
    it 'keeps an ordinary name' do
      expect(described_class.final_name('a.zip')).to(eq('a.zip'))
    end

    it 'appends an underscore to a name that ends like a partial file' do
      expect(described_class.final_name('a.leechtop-part')).to(eq('a.leechtop-part_'))
    end
  end
end
