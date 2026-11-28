# typed: false
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(LeechtopDownloader::FileManager) do
  let(:filename)      { 'test_file.bin'                    }
  let(:downloads_dir) { 'downloads'                        }
  let(:filepath)      { File.join(downloads_dir, filename) }
  let(:file_content)  { 'mock data'                        }
  let(:io)            { StringIO.new(file_content)         }

  describe '.discard' do
    it 'closes a stream' do
      described_class.discard(io)
      expect(io).to(be_closed)
    end

    it 'closes and deletes a temporary file' do
      tempfile = Tempfile.new('download')
      path = tempfile.path
      described_class.discard(tempfile)
      expect([tempfile.closed?, File.exist?(path)]).to(eq([true, false]))
    end

    it 'deletes a temporary file of a subclass of Tempfile as well' do
      tempfile = Class.new(Tempfile).new('download')
      expect { described_class.discard(tempfile) }
        .to(change(tempfile, :path).to(nil))
    end
  end

  describe '.save_stream' do
    it 'LT-REQ-003, BUG-LT-001: saves the IO stream into the specified directory, creating it' do
      described_class.save_stream(io, filename, downloads_dir)
      expect(File.read(filepath)).to(eq(file_content))
    end

    it 'LT-REQ-004: returns the metric byte size of the written file and its filename' do
      expect(described_class.save_stream(StringIO.new('ポケ'), filename, downloads_dir)).to(eq([6, filename]))
    end

    it 'saves into the current directory by default' do
      described_class.save_stream(io, filename)
      expect(File.read(filename)).to(eq(file_content))
    end

    it 'LT-REQ-004: copies the stream in chunks of 8 kB (metric)' do
      allow(io).to(receive(:read).and_call_original)
      described_class.save_stream(io, filename, downloads_dir)
      expect(io).to(have_received(:read).with(8_000).twice)
    end

    it 'copies streams larger than one chunk completely' do
      content = Random.new(1).bytes(20_000)
      described_class.save_stream(StringIO.new(content), filename, downloads_dir)
      expect(File.binread(filepath)).to(eq(content))
    end

    it 'reports the bytes received so far before each chunk is written, the chunk included (BUG-LT-018)' do
      received = []
      described_class.save_stream(StringIO.new('x' * 20_000), filename, downloads_dir) { |size| received.push(size) }
      expect(received).to(eq([8_000, 16_000, 20_000]))
    end

    it 'saves the stream completely when a block is given' do
      content = Random.new(1).bytes(20_000)
      described_class.save_stream(StringIO.new(content), filename, downloads_dir) { |size| size }
      expect(File.binread(filepath)).to(eq(content))
    end

    it 'saves a download that Down opened, chunk by chunk' do
      chunks = Array.new(5) { |index| Random.new(index).bytes(7_000) }
      # Down::ChunkedIO consumes the chunks it is given: the expected content is taken before the copy.
      content = chunks.join
      described_class.save_stream(opened_download(chunks: chunks), filename, downloads_dir)
      expect(File.binread(filepath)).to(eq(content))
    end

    context 'when the block stops the copy (BUG-LT-018)' do
      let(:io) { StringIO.new('x' * 20_000) }

      it 'raises the error of the block, leaving neither a file nor the partial file behind', :aggregate_failures do
        expect { described_class.save_stream(io, filename, downloads_dir) { |size| raise(IOError) if size > 10_000 } }
          .to(raise_error(IOError))
        expect(Dir.children(downloads_dir)).to(be_empty)
      end

      it 'stops reading the stream' do
        expect { described_class.save_stream(io, filename, downloads_dir) { |size| raise(IOError) if size > 10_000 } }
          .to(raise_error(IOError).and(change(io, :pos).from(0).to(16_000)))
      end
    end

    it 'LT-REQ-005: stamps the saved file with the current UTC time' do
      now = Time.utc(2026, 1, 1, 12, 0, 0)
      allow(Time).to(receive(:now).and_return(now.getlocal('+05:00')))
      described_class.save_stream(io, filename, downloads_dir)
      expect([File.atime(filepath), File.mtime(filepath)]).to(eq([now, now]))
    end

    it 'treats a destination whose name starts with a pipe as a directory, never as a command' do
      described_class.save_stream(io, filename, '|echo')
      expect(File.read(File.join('|echo', filename))).to(eq(file_content))
    end

    it 'never writes outside the destination directory' do
      described_class.save_stream(io, '../escaped.bin', downloads_dir)
      expect(Dir.children(Dir.pwd)).to(eq([downloads_dir]))
    end

    it 'saves a name with path separators as a single file name' do
      expect(described_class.save_stream(io, '../escaped.bin', downloads_dir)).to(eq([9, '__escaped.bin']))
    end

    it 'leaves nothing but the saved file in the destination' do
      described_class.save_stream(io, filename, downloads_dir)
      expect(Dir.children(downloads_dir)).to(eq([filename]))
    end

    it 'writes to a partial file of its own, so that the final name only ever holds a complete file' do
      allow(File).to(receive(:open).and_call_original)
      described_class.save_stream(io, filename, downloads_dir)
      expect(File).to(have_received(:open).with(%r{\Adownloads/test_file\.bin\.\h{8}\.leechtop-part\z}, 'wbx'))
    end

    it 'names the partial file differently for every download' do
      paths = []
      allow(described_class).to(receive(:copy_chunks)) { |_io, part| paths.push(File.basename(part)).size }
      %w[one two].each { |directory| described_class.save_stream(StringIO.new('x'), 'same.bin', directory) }
      expect(paths.uniq).to(match(Array.new(2) { /\Asame\.bin\.\h{8}\.leechtop-part\z/ }))
    end

    context 'when something already has the name of the partial file (regression)' do
      let(:downloads_dir) { 'taken' }

      before do
        FileUtils.mkdir_p('taken')
        File.write('victim.txt', 'hello')
        allow(SecureRandom).to(receive(:hex).with(4).and_return('0badcafe'))
      end

      it 'never writes to a file that exists, and does not remove it', :aggregate_failures do
        File.write('taken/test_file.bin.0badcafe.leechtop-part', 'of another run')
        expect { described_class.save_stream(io, filename, 'taken') }
          .to(raise_error(Errno::EEXIST))
        expect(Dir.glob('taken/*').map { |path| [path, File.read(path)] })
          .to(eq([['taken/test_file.bin.0badcafe.leechtop-part', 'of another run']]))
      end

      it 'never writes through a symbolic link, and leaves the link and its target alone', :aggregate_failures do
        File.symlink(File.expand_path('victim.txt'), 'taken/test_file.bin.0badcafe.leechtop-part')
        expect { described_class.save_stream(io, filename, 'taken') }
          .to(raise_error(Errno::EEXIST))
        expect([File.read('victim.txt'), Dir.glob('taken/*').map { |path| File.symlink?(path) }])
          .to(eq(['hello', [true]]))
      end
    end

    context 'when a file named like the partial file of earlier versions exists (regression)' do
      before do
        FileUtils.mkdir_p(downloads_dir)
        File.write("#{filepath}.leechtop-part", 'a complete download')
      end

      it 'keeps that file', :aggregate_failures do
        described_class.save_stream(io, filename, downloads_dir)
        expect(File.read("#{filepath}.leechtop-part")).to(eq('a complete download'))
        expect(File.read(filepath)).to(eq(file_content))
      end
    end

    it 'never saves a file under a name that ends like a partial file: an underscore is appended' do
      expect(described_class.save_stream(io, 'a.zip.0badcafe.leechtop-part', downloads_dir))
        .to(eq([9, 'a.zip.0badcafe.leechtop-part_']))
    end

    context 'when the server sent fewer bytes than it announced (regression)' do
      let(:io) { opened_download(chunks: ['x' * 9_000, 'x' * 11_000], size: 50_000) }

      it 'fails instead of saving a truncated file, leaving nothing behind', :aggregate_failures do
        incomplete = 'The download is incomplete: received 20000 of 50000 bytes.'
        expect { described_class.save_stream(io, filename, downloads_dir) }
          .to(raise_error(LeechtopDownloader::Client::DownloadError, incomplete))
        expect(Dir.children(downloads_dir)).to(be_empty)
      end

      it 'fails for a subclass of the stream Down opens as well' do
        download = opened_download(chunks: ['x'], size: 2, type: Class.new(Down::ChunkedIO))
        expect { described_class.save_stream(download, filename, downloads_dir) }
          .to(raise_error(LeechtopDownloader::Client::DownloadError))
      end
    end

    it 'fails when the server sent more bytes than it announced' do
      expect { described_class.save_stream(opened_download(chunks: ['xyz'], size: 2), filename, downloads_dir) }
        .to(raise_error(LeechtopDownloader::Client::DownloadError, /received 3 of 2 bytes/))
    end

    it 'saves a download of exactly the announced size' do
      expect(described_class.save_stream(opened_download(chunks: %w[ab c], size: 3), filename, downloads_dir))
        .to(eq([3, filename]))
    end

    it 'saves a download without an announced size (a compressed or a chunked response)' do
      expect(described_class.save_stream(opened_download(chunks: %w[ab c]), filename, downloads_dir))
        .to(eq([3, filename]))
    end

    it 'does not compare the size of a stream that Down did not open' do
      stream = StringIO.new('abc')
      stream.read(1)
      expect(described_class.save_stream(stream, filename, downloads_dir)).to(eq([2, filename]))
    end

    context 'when another run takes the final name just before the file gets it (regression)' do
      before do
        allow(File).to(receive(:link).and_wrap_original) do |link, partial, target|
          File.write(target, 'of another run') if target == filepath
          link.call(partial, target)
        end
      end

      it 'does not replace that file: the next free name is taken (LT-REQ-006)', :aggregate_failures do
        expect { described_class.save_stream(io, filename, downloads_dir) }
          .to(output("Warning: File 'test_file.bin' already exists. Saving as 'test_file_1.bin'\n").to_stdout)
        expect([filepath, 'downloads/test_file_1.bin'].map { |path| File.read(path) })
          .to(eq(['of another run', file_content]))
        expect(Dir.children(downloads_dir).size).to(eq(2))
      end
    end

    context 'when the file system has no hard links' do
      before { allow(File).to(receive(:link).and_raise(Errno::EPERM)) }

      it 'renames the partial file instead', :aggregate_failures do
        expect(described_class.save_stream(io, filename, downloads_dir)).to(eq([9, filename]))
        expect(Dir.children(downloads_dir)).to(eq([filename]))
        expect(File.read(filepath)).to(eq(file_content))
      end
    end

    context 'when a symbolic link that leads nowhere has the name of the file (regression)' do
      before do
        FileUtils.mkdir_p(downloads_dir)
        File.symlink(File.expand_path('missing'), filepath)
      end

      it 'treats the name as taken, and never writes through the link', :aggregate_failures do
        expect { expect(described_class.save_stream(io, filename, downloads_dir)).to(eq([9, 'test_file_1.bin'])) }
          .to(output(/Saving as 'test_file_1.bin'/).to_stdout)
        expect([File.symlink?(filepath), File.exist?('missing')]).to(eq([true, false]))
      end

      it 'skips a counted name that such a link has, too', :aggregate_failures do
        File.symlink(File.expand_path('missing'), File.join(downloads_dir, 'test_file_1.bin'))
        expect { expect(described_class.save_stream(io, filename, downloads_dir)).to(eq([9, 'test_file_2.bin'])) }
          .to(output(/Saving as 'test_file_2.bin'/).to_stdout)
      end
    end

    context 'when the copy is interrupted (regression)' do
      let(:io) { StringIO.new(Random.new(1).bytes(20_000)) }

      before do
        chunks = 0
        allow(io).to(receive(:read).and_wrap_original) do |read, size|
          raise(Interrupt) if (chunks += 1) > 1

          read.call(size)
        end
      end

      it 'leaves neither a truncated file nor the partial file behind', :aggregate_failures do
        expect { described_class.save_stream(io, filename, downloads_dir) }
          .to(raise_error(Interrupt))
        expect(Dir.children(downloads_dir)).to(be_empty)
      end
    end

    context 'when the name is taken while the file is being written' do
      before do
        allow(io).to(receive(:read).and_wrap_original) do |read, size|
          File.write(filepath, 'written meanwhile')
          read.call(size)
        end
      end

      it 'does not overwrite that file (LT-REQ-006)', :aggregate_failures do
        expect { described_class.save_stream(io, filename, downloads_dir) }
          .to(output(/Saving as 'test_file_1.bin'/).to_stdout)
        expect(File.read(filepath)).to(eq('written meanwhile'))
      end
    end

    context 'when LT-REQ-006 is triggered and the file already exists' do
      before do
        FileUtils.mkdir_p(downloads_dir)
        File.write(filepath, 'existing data')
      end

      it 'does not overwrite the existing file', :aggregate_failures do
        expect { described_class.save_stream(io, filename, downloads_dir) }
          .to(output.to_stdout)
        expect(File.read(filepath)).to(eq('existing data'))
      end

      it 'appends _1 to the filename and warns about it', :aggregate_failures do
        expect { described_class.save_stream(io, filename, downloads_dir) }
          .to(output("Warning: File 'test_file.bin' already exists. Saving as 'test_file_1.bin'\n").to_stdout)
        expect(File.read(File.join(downloads_dir, 'test_file_1.bin'))).to(eq(file_content))
      end

      it 'appends _2 if _1 also exists', :aggregate_failures do
        File.write(File.join(downloads_dir, 'test_file_1.bin'), 'existing _1 data')
        expect { described_class.save_stream(io, filename, downloads_dir) }
          .to(output(/Saving as 'test_file_2.bin'/).to_stdout)
        expect(File.read(File.join(downloads_dir, 'test_file_2.bin'))).to(eq(file_content))
      end

      it 'returns the byte size and the new filename', :aggregate_failures do
        result = nil
        expect { result = described_class.save_stream(io, filename, downloads_dir) }
          .to(output.to_stdout)
        expect(result).to(eq([file_content.bytesize, 'test_file_1.bin']))
      end

      it 'appends the counter to names without an extension' do
        File.write(File.join(downloads_dir, 'README'), '')
        expect { described_class.save_stream(io, 'README', downloads_dir) }
          .to(output(/Saving as 'README_1'/).to_stdout)
      end
    end
  end
end
