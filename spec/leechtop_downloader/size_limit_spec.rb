# typed: false
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(LeechtopDownloader::SizeLimit) do
  subject(:limit) { described_class.new(bytes: 10) }

  let(:unlimited) { described_class.new(bytes: nil) }

  describe 'the default' do
    it 'is 20 GB, in metric units (LT-REQ-004)' do
      expect([described_class::DEFAULT_MEGABYTES, described_class::DEFAULT_BYTES]).to(eq([20_000, 20_000_000_000]))
    end
  end

  describe '.megabytes_to_bytes' do
    it 'converts metric megabytes into bytes (LT-REQ-004)' do
      expect(described_class.megabytes_to_bytes(20_000)).to(eq(20_000_000_000))
    end

    it 'returns a whole number of bytes for a fraction of a megabyte' do
      expect(described_class.megabytes_to_bytes(0.0000029)).to(be(2))
    end

    it 'returns nil, no limit, for 0' do
      expect([described_class.megabytes_to_bytes(0), described_class.megabytes_to_bytes(0.0)]).to(eq([nil, nil]))
    end
  end

  describe '#check_announced' do
    it 'raises when the server announces more bytes than the limit' do
      expect { limit.check_announced(opened_download(size: 11)) }
        .to(raise_error(
          described_class::Exceeded,
          'The server announces a file of 11 bytes, more than the size limit of 10 bytes (see --max-size).'
        ))
    end

    it 'checks a download of a subclass of Down::ChunkedIO as well' do
      expect { limit.check_announced(opened_download(size: 11, type: Class.new(Down::ChunkedIO))) }
        .to(raise_error(described_class::Exceeded))
    end

    it 'raises an error of the application' do
      expect(described_class::Exceeded.superclass).to(be(LeechtopDownloader::Error))
    end

    it 'accepts a file of exactly the limit' do
      expect { limit.check_announced(opened_download(size: 10)) }
        .not_to(raise_error)
    end

    it 'accepts a download whose size the server does not announce' do
      expect { limit.check_announced(opened_download(size: nil)) }
        .not_to(raise_error)
    end

    it 'accepts a stream that is not an opened download: nothing announced its size' do
      expect { limit.check_announced(StringIO.new('more than ten bytes')) }
        .not_to(raise_error)
    end

    it 'accepts any size when there is no limit' do
      expect { unlimited.check_announced(opened_download(size: 10**15)) }
        .not_to(raise_error)
    end
  end

  describe '#check_received' do
    it 'raises when more bytes than the limit were received' do
      expect { limit.check_received(11) }
        .to(raise_error(
          described_class::Exceeded,
          'The file is larger than the size limit of 10 bytes (see --max-size); the download was stopped.'
        ))
    end

    it 'accepts exactly the limit' do
      expect { limit.check_received(10) }
        .not_to(raise_error)
    end

    it 'accepts any size when there is no limit' do
      expect { unlimited.check_received(10**15) }
        .not_to(raise_error)
    end
  end
end
