# typed: false
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(LeechtopDownloader::Filename) do
  describe '.sanitize' do
    it 'keeps an ordinary file name' do
      expect(described_class.sanitize('Vol. 1 [Raw].zip')).to(eq('Vol. 1 [Raw].zip'))
    end

    it 'replaces path separators, so that the file stays inside the destination directory' do
      expect(described_class.sanitize('etc/a\\b.zip')).to(eq('etc_a_b.zip'))
    end

    it 'replaces NUL bytes' do
      expect(described_class.sanitize("a\0b.zip")).to(eq('a_b.zip'))
    end

    it 'replaces control characters, such as terminal escape sequences and newlines (regression)' do
      expect(described_class.sanitize("a\e[31mRED\nb\u0085c.zip")).to(eq('a_[31mRED_b_c.zip'))
    end

    it 'replaces bytes that are not valid in the encoding of the name (regression)' do
      expect(described_class.sanitize("a\xFFb.zip")).to(eq('a_b.zip'))
    end

    it 'removes the whitespace around the name' do
      expect(described_class.sanitize("  a b.zip\t ")).to(eq('a b.zip'))
    end

    it 'never returns a hidden file name: leading dots become one underscore (regression)' do
      expect(%w[.bash_profile ..hidden a.b.].map { |name| described_class.sanitize(name) })
        .to(eq(%w[_bash_profile _hidden a.b.]))
    end

    it 'never returns the name of the directory itself or of its parent (regression)' do
      expect(['.', '..', ' . ', '../../x'].map { |name| described_class.sanitize(name) }).to(eq(%w[_ _ _ __.._x]))
    end

    it 'returns an empty name for an empty or blank one' do
      expect(['', " \t"].map { |name| described_class.sanitize(name) }).to(eq(['', '']))
    end

    it 'keeps a name of 240 bytes' do
      name = "#{'a' * 236}.zip"
      expect(described_class.sanitize(name)).to(eq(name))
    end

    it 'shortens a longer name to 240 bytes, keeping its extension (regression)' do
      expect(described_class.sanitize("#{'a' * 300}.zip")).to(eq("#{'a' * 236}.zip"))
    end

    it 'shortens a name by whole characters, never cutting one in half' do
      # 79 characters of 3 bytes fit in the 237 bytes left by the extension.
      expect(described_class.sanitize("#{'ポ' * 100}.7z")).to(eq("#{'ポ' * 79}.7z"))
    end

    it 'keeps an extension of 16 bytes when it shortens a name' do
      extension = ".#{'e' * 15}"
      expect(described_class.sanitize("#{'a' * 300}#{extension}")).to(eq("#{'a' * 224}#{extension}"))
    end

    it 'does not treat a longer last segment as an extension' do
      expect(described_class.sanitize("a.#{'e' * 300}")).to(eq("a.#{'e' * 238}"))
    end
  end

  describe '.repair_encoding' do
    it 'fixes mojibake strings to valid UTF-8' do
      # The argument is the mojibake of the expected Japanese text (its UTF-8 bytes read as Latin-1).
      expect(described_class.repair_encoding("ã\u0083\u009Dã\u0082±")).to(eq('ポケ'))
    end

    it 'returns the original string if it is already valid UTF-8' do
      expect(described_class.repair_encoding('ポケット')).to(eq('ポケット'))
    end

    it 'returns the original string if it is plain ASCII' do
      expect(described_class.repair_encoding('NormalName.rar')).to(eq('NormalName.rar'))
    end

    it 'returns the original string if the fixed encoding is not valid UTF-8' do
      expect(described_class.repair_encoding('Ã')).to(eq('Ã'))
    end

    it 'returns a UTF-8 string' do
      expect(described_class.repair_encoding("ã\u0083\u009Dã\u0082±").encoding).to(eq(Encoding::UTF_8))
    end
  end

  describe '.for_download' do
    let(:named) { opened_download(headers: { content_disposition: 'attachment; filename="server.zip"' }) }

    it 'prefers the name shown on the page, the one existing files are looked up by (regression)' do
      expect(described_class.for_download(named, 'page.zip')).to(eq('page.zip'))
    end

    it 'falls back to the name the server sent (Content-Disposition) when the page shows none' do
      expect(described_class.for_download(named, '')).to(eq('server.zip'))
    end

    it 'reads the name the server sent from a subclass of Down::ChunkedIO as well' do
      download = opened_download(path: '/files/sub.zip', type: Class.new(Down::ChunkedIO))
      expect(described_class.for_download(download, '')).to(eq('sub.zip'))
    end

    it 'repairs the encoding of the name the server sent' do
      mojibake = opened_download(headers: { content_disposition: "attachment; filename=\"ã\u0083\u009Dã\u0082±.zip\"" })
      expect(described_class.for_download(mojibake, '')).to(eq('ポケ.zip'))
    end

    it 'falls back to the last segment of the URL that answered when the server names no file' do
      expect(described_class.for_download(opened_download(path: '/files/My%20File.zip'), '')).to(eq('My File.zip'))
    end

    it 'uses the name shown on the page when neither the server nor the URL names the file' do
      expect(described_class.for_download(opened_download(path: '/'), 'page.zip')).to(eq('page.zip'))
    end

    it 'sanitizes the name' do
      unsafe = opened_download(headers: { content_disposition: 'attachment; filename="../.profile"' })
      expect([described_class.for_download(unsafe, ''), described_class.for_download(unsafe, 'a/b')])
        .to(eq(%w[__.profile a_b]))
    end

    it 'skips a name that is blank once sanitized' do
      expect(described_class.for_download(named, ' ')).to(eq('server.zip'))
    end

    it 'falls back to a name made from the current UTC time when the name the server sent is blank' do
      blank = opened_download(headers: { content_disposition: 'attachment; filename=" "' })
      allow(Time).to(receive(:now).and_return(Time.at(1_767_268_800)))
      expect(described_class.for_download(blank, '')).to(eq('leechtop_1767268800.bin'))
    end

    it 'falls back to a name made from the current UTC time when neither the server nor the URL names the file' do
      allow(Time).to(receive(:now).and_return(Time.at(1_767_268_800)))
      expect(described_class.for_download(opened_download(path: ''), '')).to(eq('leechtop_1767268800.bin'))
    end

    it 'ignores streams that do not come from Down' do
      io = StringIO.new('data')
      io.define_singleton_method(:original_filename) { 'ignored.zip' }
      expect(described_class.for_download(io, '')).to(start_with('leechtop_'))
    end

    it 'falls back to a name made from the current UTC time when no name is known' do
      allow(Time).to(receive(:now).and_return(Time.new(2026, 1, 1, 14, 0, 0, '+02:00')))
      expect(described_class.for_download(StringIO.new('data'), '')).to(eq('leechtop_1767268800.bin'))
    end
  end
end
