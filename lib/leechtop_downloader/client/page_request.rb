# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'faraday'
require 'sorbet-runtime'
require 'uri'

require_relative 'download_error'

module LeechtopDownloader
  class Client
    # Sends the page requests (everything but the download of the file itself) and returns the body of their
    # successful responses.
    module PageRequest
      extend T::Sig

      # Timeouts (in seconds) of every page request.
      REQUEST_OPTIONS = T.let({ open_timeout: 10, timeout: 60 }.freeze, T::Hash[Symbol, Integer])
      # The HTTP statuses that send a page request to another URL.
      REDIRECT_STATUSES = [301, 302, 303, 307, 308].freeze
      # How many redirects a page request follows before it gives up.
      REDIRECT_LIMIT = 5
      private_constant :REQUEST_OPTIONS, :REDIRECT_STATUSES, :REDIRECT_LIMIT

      # Requests a page; when the server answers with a redirect, requests the page it redirects to instead.
      # @param url [String] The URL of the page.
      # @param redirects [Integer] How many redirects may still be followed.
      # @return [String] The body of the first page that is not a redirect.
      # @raise [DownloadError] when the page cannot be loaded, redirects too often or to an invalid location.
      sig { params(url: String, redirects: Integer).returns(String) }
      def self.get(url, redirects = REDIRECT_LIMIT)
        request('Failed to load page') do |connection|
          response = connection.get(url)
          next response unless redirects.positive? && REDIRECT_STATUSES.include?(response.status)

          return get(resolve(url, response['location'].to_s), redirects - 1)
        end
      end

      # The URL a redirect leads to.
      # @param url [String] The URL of the page that redirects.
      # @param location [String] The Location header of its response (absolute or relative; empty when missing).
      # @return [String] The absolute URL.
      # @raise [URI::Error] when the location is not a valid URL.
      sig { params(url: String, location: String).returns(String) }
      def self.resolve(url, location)
        URI.join(url, location).to_str
      end

      # Posts a form to the AJAX endpoint of the site.
      # @param url [String] The URL of the endpoint.
      # @param form [Hash{Symbol => String}] The fields of the form.
      # @return [String] The body of the response.
      # @raise [DownloadError] when the request fails.
      sig { params(url: String, form: T::Hash[Symbol, String]).returns(String) }
      def self.post(url, form)
        # Faraday sends a Hash body form-encoded.
        request('AJAX request failed') { |connection| connection.post(url, form) }
      end

      # Sends one request with the page timeouts and returns the body of its successful response.
      # @param failure [String] What failed, the start of the error message.
      # @yieldparam connection [Faraday::Connection] The connection to send the request with.
      # @yieldreturn [Faraday::Response] The response of the request.
      # @return [String] The body of the response.
      # @raise [DownloadError] when the server cannot be reached or does not answer with HTTP 200.
      sig do
        params(failure: String, blk: T.proc.params(connection: Faraday::Connection).returns(Faraday::Response))
          .returns(String)
      end
      def self.request(failure, &blk)
        response = yield(Faraday.new(request: REQUEST_OPTIONS))
        successful(failure, response.status) { response.body }
      rescue Faraday::Error, URI::Error => error
        raise(DownloadError, "#{failure}: #{error}")
      end

      # Returns the body of a response if its status is HTTP 200.
      # @param failure [String] What failed, the start of the error message.
      # @param status [Integer] The HTTP status of the response.
      # @yieldreturn [String] The body of the response.
      # @return [String] The body of the response.
      # @raise [DownloadError] when the status is not HTTP 200.
      sig { params(failure: String, status: Integer, blk: T.proc.returns(String)).returns(String) }
      def self.successful(failure, status, &blk)
        status == 200 ? yield : raise(DownloadError, "#{failure}: HTTP #{status}")
      end

      private_class_method :resolve, :request, :successful
    end
  end
end
