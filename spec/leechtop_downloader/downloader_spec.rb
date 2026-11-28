# typed: false
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(LeechtopDownloader::Downloader) do
  subject(:downloader) { described_class.new(skip_existing: skip_existing, destination: 'downloads') }

  let(:skip_existing) { true                                   }
  let(:url)           { 'https://leechtop.com/example'         }
  let(:direct_link)   { 'https://cdn.example/files/MyFile.zip' }

  describe '#process' do
    context 'with a leechtop.com file page' do
      let(:download_report) do
        "Downloading: #{url}\nBypassing countdown and extracting direct link...\n" \
          "Starting download of file: MyFile.zip...\nSuccessfully downloaded MyFile.zip (9 bytes)\n"
      end

      before { stub_download(url, 'file data', filename: 'MyFile.zip', direct_link: direct_link) }

      it 'LT-REQ-002, LT-REQ-003: downloads the file into the destination, reporting each step', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output(download_report).to_stdout)
        expect(File.read('downloads/MyFile.zip')).to(eq('file data'))
      end

      it 'leaves nothing but the file in the destination', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output.to_stdout)
        expect(Dir.children('downloads')).to(eq(['MyFile.zip']))
      end

      it 'downloads the file even when a lock file was left behind by a killed run (regression)', :aggregate_failures do
        FileUtils.mkdir_p('downloads')
        File.write('downloads/MyFile.zip.lock', '')
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded MyFile.zip/).to_stdout)
        expect(downloader.failures).to(eq(0))
      end
    end

    context 'with the download it opens (BUG-LT-018)' do
      let(:opened) { [] }

      before do
        stub_download(url, 'file data', filename: 'MyFile.zip', direct_link: direct_link)
        allow(LeechtopDownloader::Client).to(receive(:download_from_html).and_wrap_original) do |download, html|
          opened.push(download.call(html)).last
        end
      end

      it 'closes it once the file is saved', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output.to_stdout)
        expect(opened.map(&:closed?)).to(eq([true]))
      end

      it 'closes it when saving the file fails', :aggregate_failures do
        allow(LeechtopDownloader::FileManager).to(receive(:save_stream).and_raise(Errno::ENOSPC))
        expect { downloader.process(url) }
          .to(output(/^Error downloading #{url}: No space left on device\n\z/).to_stdout)
        expect(opened.map(&:closed?)).to(eq([true]))
      end

      it 'never buffers the file in a temporary file', :aggregate_failures do
        allow(Tempfile).to(receive(:new).and_call_original)
        expect { downloader.process(url) }
          .to(output.to_stdout)
        expect(Tempfile).not_to(have_received(:new))
      end
    end

    context 'with a file of several chunks (BUG-LT-018)' do
      let(:content) { Random.new(1).bytes(50_000) }
      let(:copies)  { []                          }

      before do
        stub_download(url, content, filename: 'MyFile.zip', direct_link: direct_link)
        allow(LeechtopDownloader::FileManager).to(receive(:copy_chunks).and_wrap_original) do |copy, io, file, &block|
          copies.push([io.class, file.path])
          copy.call(io, file, &block)
        end
      end

      it 'streams the opened download into the partial file of the destination', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded MyFile.zip \(50000 bytes\)/).to_stdout)
        expect(copies).to(eq([[Down::ChunkedIO, 'downloads/MyFile.zip.leechtop-part']]))
      end

      it 'saves every byte and leaves nothing but the file in the destination', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output.to_stdout)
        expect(File.binread('downloads/MyFile.zip')).to(eq(content))
        expect(Dir.children('downloads')).to(eq(['MyFile.zip']))
      end
    end

    context 'with a size limit (BUG-LT-018)' do
      subject(:downloader) { described_class.new(skip_existing: true, destination: 'downloads', max_size: 10_000) }

      let(:opened) { [] }
      let(:stopped) do
        "Error downloading #{url}: The file is larger than the size limit of 10000 bytes (see --max-size); the " \
          "download was stopped.\n"
      end

      before do
        allow(LeechtopDownloader::FileManager).to(receive(:save_stream).and_call_original)
        allow(LeechtopDownloader::Client).to(receive(:download_from_html).and_wrap_original) do |download, html|
          opened.push(download.call(html)).last
        end
      end

      # Stubs a file of +bytes+ bytes, served with +headers+.
      define_method(:stub_sized_download) do |bytes, **headers|
        stub_download(url, 'x' * bytes, filename: 'MyFile.zip', direct_link: direct_link, headers: headers)
      end

      it 'refuses a file the server announces as larger (Content-Length)' do
        stub_sized_download(10_001, content_length: '10001')
        expect { downloader.process(url) }
          .to(output(/: The server announces a file of 10001 bytes, more than the size limit of 10000 bytes/).to_stdout)
      end

      it 'refuses it before anything is read or written', :aggregate_failures do
        stub_sized_download(10_001, content_length: '10001')
        expect { downloader.process(url) }
          .to(output.to_stdout)
        expect(LeechtopDownloader::FileManager).not_to(have_received(:save_stream))
        expect(Dir.glob('**/*')).to(be_empty)
      end

      it 'counts the file it refuses as a failure, and closes its download', :aggregate_failures do
        stub_sized_download(10_001, content_length: '10001')
        expect { downloader.process(url) }
          .to(output.to_stdout)
        expect([downloader.failures, opened.map(&:closed?)]).to(eq([1, [true]]))
      end

      it 'stops a download that turns out larger when the server announces no size', :aggregate_failures do
        stub_sized_download(50_000)
        expect { downloader.process(url) }
          .to(output(end_with(stopped)).to_stdout)
        expect([Dir.children('downloads'), downloader.failures]).to(eq([[], 1]))
      end

      it 'stops a download that turns out larger than the size the server announced', :aggregate_failures do
        stub_sized_download(50_000, content_length: '5')
        expect { downloader.process(url) }
          .to(output(end_with(stopped)).to_stdout)
        expect([Dir.children('downloads'), downloader.failures]).to(eq([[], 1]))
      end

      it 'closes the download it stops', :aggregate_failures do
        stub_sized_download(50_000)
        expect { downloader.process(url) }
          .to(output.to_stdout)
        expect(opened.map(&:closed?)).to(eq([true]))
      end

      it 'downloads a file of exactly the limit', :aggregate_failures do
        stub_sized_download(10_000, content_length: '10000')
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded MyFile.zip \(10000 bytes\)/).to_stdout)
        expect(downloader.failures).to(eq(0))
      end
    end

    context 'with a size limit, while a file without an announced size arrives (BUG-LT-018)' do
      subject(:downloader) { described_class.new(skip_existing: true, destination: 'downloads', max_size: 10_000) }

      let(:served) { [] }
      let(:body) do
        Enumerator.new do |chunks|
          10.times do |index|
            served.push(index)
            chunks << ('x' * 6_000)
          end
        end
      end

      before do
        stub_page(url, file_page(filename: 'MyFile.zip'))
        stub_direct_link(direct_link)
        allow(Down).to(receive(:open).and_return(opened_download(chunks: body)))
      end

      it 'stops reading from the server as soon as the limit is passed', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output(/the download was stopped/).to_stdout)
        expect(served.size).to(be <= 4)
      end
    end

    context 'without a size limit (BUG-LT-018)' do
      subject(:downloader) { described_class.new(skip_existing: true, destination: 'downloads', max_size: nil) }

      it 'downloads a file of any announced size' do
        stub_download(url, 'data', filename: 'MyFile.zip', headers: { content_length: (10**15).to_s })
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded MyFile.zip \(4 bytes\)/).to_stdout)
      end
    end

    context 'with the default size limit (BUG-LT-018)' do
      it 'is 20 GB' do
        expect(downloader.max_size).to(eq(20_000_000_000))
      end

      it 'refuses a file the server announces as larger' do
        stub_download(url, 'data', filename: 'MyFile.zip', headers: { content_length: '20000000001' })
        expect { downloader.process(url) }
          .to(output(/a file of 20000000001 bytes, more than the size limit of 20000000000 bytes/).to_stdout)
      end

      it 'downloads a file the server announces as exactly 20 GB' do
        stub_download(url, 'data', filename: 'MyFile.zip', headers: { content_length: '20000000000' })
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded MyFile.zip/).to_stdout)
      end
    end

    context 'when the connection fails while the file is read (BUG-LT-018)' do
      let(:broken) do
        Enumerator.new do |chunks|
          chunks << ('x' * 9_000)
          raise(Down::ConnectionError, 'connection reset')
        end
      end

      before do
        stub_page(url, file_page(filename: 'MyFile.zip'))
        stub_direct_link(direct_link)
        allow(Down).to(receive(:open).and_return(opened_download(chunks: broken)))
      end

      it 'reports it like any other network failure, leaving nothing behind', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output(/^Error downloading #{url}: Network or extraction failure: connection reset\n\z/).to_stdout)
        expect([Dir.children('downloads'), downloader.failures]).to(eq([[], 1]))
      end
    end

    context 'when a previous run was interrupted while it saved the file (regression)' do
      before do
        stub_download(url, 'file data', filename: 'MyFile.zip', direct_link: direct_link)
        allow(LeechtopDownloader::FileManager).to(receive(:copy_chunks).and_raise(Interrupt))
      end

      it 'downloads the file again instead of skipping a truncated one', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output.to_stdout.and(raise_error(Interrupt)))
        allow(LeechtopDownloader::FileManager).to(receive(:copy_chunks).and_call_original)
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded MyFile.zip \(9 bytes\)/).to_stdout)
      end
    end

    context 'when the file already exists (LT-REQ-006)' do
      before do
        stub_download(url, 'new data', filename: 'MyFile.zip', direct_link: direct_link)
        FileUtils.mkdir_p('downloads')
        File.write('downloads/MyFile.zip', 'old data')
      end

      it 'skips the download when skip_existing is true', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output(/^File MyFile.zip already exists. Skipping.\n\z/).to_stdout)
        expect(a_request(:get, direct_link)).not_to(have_been_made)
      end
    end

    context 'when the file already exists and skip_existing is false' do
      let(:skip_existing) { false }

      before do
        stub_download(url, 'new data', filename: 'MyFile.zip', direct_link: direct_link)
        FileUtils.mkdir_p('downloads')
        File.write('downloads/MyFile.zip', 'old data')
      end

      it 'downloads the file under a new name, keeping the existing file', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded MyFile_1.zip/).to_stdout)
        expect(File.read('downloads/MyFile.zip')).to(eq('old data'))
      end
    end

    context 'when the page shows no file name' do
      before do
        stub_download(url, 'file data', filename: '', direct_link: direct_link)
        FileUtils.mkdir_p('downloads')
      end

      it 'downloads the file even though the destination directory exists', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output(/Starting download of file: unknown.../).to_stdout)
        expect(Dir.children('downloads')).to(eq(['MyFile.zip']))
      end

      it 'names the file after the current UTC time when the server does not name it either' do
        stub_download(url, 'file data', filename: '', direct_link: 'https://cdn.example/')
        allow(Time).to(receive(:now).and_return(Time.at(1_767_268_800)))
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded leechtop_1767268800.bin/).to_stdout)
      end
    end

    context 'when the server names the file differently than the page (regression)' do
      before do
        stub_download(
          url,
          'file data',
          filename: 'Page name.zip',
          direct_link: direct_link,
          headers: { content_disposition: 'attachment; filename="Server name.zip"' }
        )
      end

      it 'saves the file under the name shown on the page, the one existing files are looked up by' do
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded Page name.zip/).to_stdout)
      end

      it 'skips the file on the next run instead of downloading it again', :aggregate_failures do
        expect { 2.times { downloader.process(url) } }
          .to(output(/Successfully downloaded Page name.zip.*^File Page name.zip already exists. Skipping.\n\z/m)
          .to_stdout)
        expect(Dir.children('downloads')).to(eq(['Page name.zip']))
      end
    end

    context 'when the page shows no file name but the server names the file' do
      before do
        stub_download(
          url,
          'file data',
          filename: '',
          direct_link: direct_link,
          headers: { content_disposition: 'attachment; filename="Server name.zip"' }
        )
      end

      it 'saves the file under the name the server sent' do
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded Server name.zip/).to_stdout)
      end
    end

    context 'when a file name contains path separators (regression)' do
      it 'saves a page title with a slash as a single file inside the destination', :aggregate_failures do
        stub_download(url, 'data', filename: 'Vol 1/2.zip', direct_link: 'https://cdn.example/')
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded Vol 1_2.zip/).to_stdout)
        expect(Dir.children('downloads')).to(eq(['Vol 1_2.zip']))
      end

      it 'never lets the server write outside the destination', :aggregate_failures do
        stub_download(url, 'data', filename: '', headers: { content_disposition: 'attachment; filename="../evil"' })
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded __evil/).to_stdout)
        expect(Dir.children('.')).to(eq(['downloads']))
      end
    end

    context 'when a file name is unsafe (regression)' do
      it 'never creates a hidden file', :aggregate_failures do
        stub_download(url, 'data', filename: '', headers: { content_disposition: 'attachment; filename=".profile"' })
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded _profile/).to_stdout)
        expect(Dir.children('downloads')).to(eq(['_profile']))
      end

      it 'does not take the destination directory for an existing file when the page title is a dot' do
        stub_download(url, 'data', filename: '.', direct_link: direct_link)
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded _ \(4 bytes\)/).to_stdout)
      end

      it 'saves a file whose name is longer than the file system allows under a shortened name', :aggregate_failures do
        stub_download(url, 'data', filename: "#{'ポ' * 100}.zip", direct_link: direct_link)
        expect { downloader.process(url) }
          .to(output(/Successfully downloaded #{'ポ' * 78}.zip/).to_stdout)
        expect(downloader.failures).to(eq(0))
      end
    end

    context 'when the download fails' do
      before { stub_page(url, 'gone', status: 404) }

      it 'reports the error instead of raising it' do
        expect { downloader.process(url) }
          .to(output(/^Error downloading #{url}: Failed to load page: HTTP 404\n\z/)
          .to_stdout)
      end

      it 'counts the failure' do
        expect { downloader.process(url) }
          .to(output.to_stdout.and(change(downloader, :failures).from(0).to(1)))
      end
    end

    context 'when the destination cannot be written to (regression)' do
      before do
        stub_download(url, 'file data', filename: 'MyFile.zip', direct_link: direct_link)
        File.write('downloads', 'a file, not a directory')
      end

      it 'reports the error of the file system instead of raising it', :aggregate_failures do
        expect { downloader.process(url) }
          .to(output(/^Error downloading #{url}: File exists .*downloads\n\z/).to_stdout)
        expect(downloader.failures).to(eq(1))
      end
    end

    context 'with something that is not an http(s) URL (regression)' do
      let(:invalid) do
        ['# list', 'https://example.com/my page', 'links.tx', 'ftp://leechtop.com/a', 'https:///a', "\uFFFDhttps://b"]
      end

      it 'reports it, without requesting anything', :aggregate_failures do
        invalid.each do |input|
          expect { downloader.process(input) }
            .to(output("Error: #{input} is neither an existing file nor an http(s) URL.\n").to_stdout)
        end
        expect(downloader.failures).to(eq(invalid.size))
      end
    end

    context 'with a leechtop.com URL in another letter case' do
      let(:url) { 'HTTPS://LeechTop.com/example' }

      it 'downloads the file page, requested with a lower-case scheme and host, instead of looking for links on it' do
        stub_download('https://leechtop.com/example', 'file data', filename: 'MyFile.zip', direct_link: direct_link)
        expect { downloader.process(url) }
          .to(output(%r{\ADownloading: https://leechtop.com/example\n.*Successfully downloaded MyFile.zip}m).to_stdout)
      end
    end

    context 'with any other page' do
      let(:page_url) { 'https://example.com/some_manga'                             }
      let(:links)    { ['https://leechtop.com/file1', 'https://leechtop.com/file2'] }

      before do
        stub_page(
          page_url,
          links.map { |link| %(<a href="#{link}">x</a>) }
          .join
        )
        stub_download(links.first, 'one', filename: 'one.zip', data_p: '1')
        stub_download(links.last, 'two', filename: 'two.zip', data_p: '2')
      end

      it 'downloads every leechtop.com link on the page in order', :aggregate_failures do
        expect { downloader.process(page_url) }
          .to(output(
            /\AFetching links from: #{page_url}\nFound 2 leechtop.com link\(s\). Downloading...\n.*one.zip.*two.zip/m
          ).to_stdout)
        expect(Dir.children('downloads').sort).to(eq(%w[one.zip two.zip]))
      end

      it 'continues with the next link when one file is larger than the size limit (BUG-LT-018)', :aggregate_failures do
        limited = described_class.new(skip_existing: true, destination: 'downloads', max_size: 3)
        stub_download(links.first, 'four', filename: 'one.zip', data_p: '1')
        expect { limited.process(page_url) }
          .to(output(/larger than the size limit of 3 bytes.*Successfully downloaded two.zip \(3 bytes\)/m).to_stdout)
        expect([Dir.children('downloads'), limited.failures]).to(eq([['two.zip'], 1]))
      end

      it 'continues with the next link when one download fails' do
        stub_page(links.first, '', status: 500)
        expect { downloader.process(page_url) }
          .to(output(/HTTP 500\n.*Successfully downloaded two.zip/m).to_stdout)
      end

      it 'reports a page without leechtop.com links' do
        stub_page(page_url, '<a href="https://example.com/a">a</a>')
        expect { downloader.process(page_url) }
          .to(output("Fetching links from: #{page_url}\nNo leechtop.com links found on #{page_url}\n").to_stdout)
      end

      it 'does not count a page without leechtop.com links as a failure', :aggregate_failures do
        stub_page(page_url, '')
        expect { downloader.process(page_url) }
          .to(output.to_stdout)
        expect(downloader.failures).to(eq(0))
      end

      it 'downloads a file once when the page links to it several times (regression)', :aggregate_failures do
        stub_page(page_url, %(<a href="#{links.first}">image</a><a href="#{links.first}">text</a>))
        expect { downloader.process(page_url) }
          .to(output(/Found 1 leechtop.com link\(s\)/).to_stdout)
        expect(Dir.children('downloads')).to(eq(['one.zip']))
      end

      it 'counts every link that fails', :aggregate_failures do
        links.each { |link| stub_page(link, '', status: 500) }
        expect { downloader.process(page_url) }
          .to(output.to_stdout)
        expect(downloader.failures).to(eq(2))
      end

      it 'reports any other error while the links are fetched, and counts it (regression)', :aggregate_failures do
        allow(LeechtopDownloader::Client).to(receive(:extract_page_links).and_raise(ArgumentError, 'unexpected'))
        expect { downloader.process(page_url) }
          .to(output(/^Error fetching links from #{page_url}: unexpected\n\z/).to_stdout)
        expect(downloader.failures).to(eq(1))
      end

      it 'reports a page that fails to load instead of raising (regression)' do
        stub_page(page_url, '', status: 503)
        report = "Fetching links from: #{page_url}\n" \
          "Error fetching links from #{page_url}: Failed to load page: HTTP 503\n"
        expect { downloader.process(page_url) }
          .to(output(report).to_stdout)
      end
    end
  end

  describe '#process_argument' do
    before { %w[a b].each { |name| stub_page("https://leechtop.com/#{name}", '', status: 404) } }

    it 'processes a URL' do
      expect { downloader.process_argument('https://leechtop.com/a') }
        .to(output(%r{\ADownloading: https://leechtop.com/a\n.*HTTP 404\n\z}m).to_stdout)
    end

    it 'processes every non-empty line of a text file, in order' do
      File.write('links.txt', "https://leechtop.com/a\n\n  \n  https://leechtop.com/b  \n")
      expect { downloader.process_argument('links.txt') }
        .to(output(%r{\ADownloading: https://leechtop.com/a\n.*\nDownloading: https://leechtop.com/b\n.*404\n\z}m)
        .to_stdout)
    end
  end

  describe '#process_argument with a text file that needs cleaning (regression)' do
    before { stub_download(url, 'file data', filename: 'MyFile.zip', direct_link: direct_link) }

    it 'continues after a line that is not a URL', :aggregate_failures do
      File.write('links.txt', "https://example.com/my page\n#{url}\n")
      expect { downloader.process_argument('links.txt') }
        .to(output(/\AError: .* is neither an existing file nor an http\(s\) URL.\n.*Successfully downloaded/m)
        .to_stdout)
      expect(downloader.failures).to(eq(1))
    end

    it 'ignores comment lines', :aggregate_failures do
      File.write('links.txt', "# my list\n  # indented comment\n#{url}\n")
      expect { downloader.process_argument('links.txt') }
        .to(output(/\ADownloading: #{url}\n.*Successfully downloaded/m).to_stdout)
      expect(downloader.failures).to(eq(0))
    end

    it 'reads a file that starts with a UTF-8 byte order mark' do
      File.write('links.txt', "\uFEFF#{url}\n")
      expect { downloader.process_argument('links.txt') }
        .to(output(/\ADownloading: #{url}\n.*Successfully downloaded/m).to_stdout)
    end

    it 'reports a line in a legacy encoding and continues with the next one', :aggregate_failures do
      File.binwrite('links.txt', "https://leechtop.com/file\xE9\n#{url}\n")
      expect { downloader.process_argument('links.txt') }
        .to(output(/\AError: .*file\uFFFD is neither .*Successfully downloaded/m).to_stdout)
      expect(downloader.failures).to(eq(1))
    end

    it 'reports a file that cannot be read, and counts it', :aggregate_failures do
      File.write('links.txt', url)
      allow(File).to(receive(:foreach).and_raise(Errno::EACCES, 'links.txt'))
      expect { downloader.process_argument('links.txt') }
        .to(output("Error reading links.txt: Permission denied - links.txt\n").to_stdout)
      expect(downloader.failures).to(eq(1))
    end
  end

  describe '.web_url' do
    it 'returns http and https URLs' do
      urls = %w[http://leechtop.com/a https://example.com/A?b=C#d]
      expect(urls.map { |candidate| described_class.web_url(candidate) }).to(eq(urls))
    end

    it 'returns the scheme and the host in lower case' do
      expect(described_class.web_url('HTTPS://Example.COM/Path')).to(eq('https://example.com/Path'))
    end

    it 'returns nil for other schemes, URLs without a host, relative paths and strings that are not URLs' do
      invalid = ['ftp://example.com/a', 'https:///a', 'http:a', 'links.tx', 'a b', '', '# x']
      expect(invalid.map { |candidate| described_class.web_url(candidate) }).to(all(be_nil))
    end
  end

  describe '.urls_in' do
    it 'leaves out comment lines, but keeps a URL with a fragment' do
      File.write('links.txt', "#a\n # b\nhttps://leechtop.com/a#b\n")
      expect(described_class.urls_in('links.txt')).to(eq(['https://leechtop.com/a#b']))
    end

    it 'drops a byte order mark, only at the start of a line' do
      File.write('links.txt', "\uFEFFa\nb\uFEFFc\n")
      expect(described_class.urls_in('links.txt')).to(eq(%W[a b\uFEFFc]))
    end

    it 'replaces bytes that are not UTF-8' do
      File.binwrite('links.txt', "a\xE9\n")
      expect(described_class.urls_in('links.txt')).to(eq(["a\uFFFD"]))
    end

    it 'returns the argument itself when it is not a file' do
      expect(described_class.urls_in('https://leechtop.com/a')).to(eq(['https://leechtop.com/a']))
    end

    it 'returns the stripped, non-empty lines of a file' do
      File.write('links.txt', " a \r\n\nb")
      expect(described_class.urls_in('links.txt')).to(eq(%w[a b]))
    end

    it 'reads the file as UTF-8, whatever the locale' do
      File.write('links.txt', 'https://leechtop.com/ポケ')
      allow(File).to(receive(:foreach).and_call_original)
      described_class.urls_in('links.txt')
      # File.foreach is called again by the Enumerator it returns, so it is called more than once.
      expect(File).to(have_received(:foreach).with('links.txt', chomp: true, encoding: Encoding::UTF_8).at_least(:once))
    end
  end

  describe '.page' do
    it 'returns the HTML of the page and the sanitized name of its file' do
      stub_page(url, file_page(filename: 'a/b.zip'))
      expect(described_class.page(url)).to(eq([file_page(filename: 'a/b.zip'), 'a_b.zip']))
    end
  end
end
