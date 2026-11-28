# typed: false
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(LeechtopDownloader::Links) do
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
end
