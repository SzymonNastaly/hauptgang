require "faraday"
require "faraday/follow_redirects"
require "stringio"

module Recipes
  # The one way a cover image is downloaded from a URL.
  class CoverImage
    MAX_BYTES = 15.megabytes
    TYPES = %w[image/jpeg image/png image/webp image/gif image/avif image/heic].freeze
    USER_AGENT = "Mozilla/5.0 (compatible; Hauptgang Recipe Importer)".freeze

    # status: :attached | :skipped
    # reason: nil | :not_https | :unsafe_url | :fetch_failed | :timeout | :not_an_image | :empty | :too_large
    Outcome = Data.define(:status, :reason) do
      def attached? = status == :attached
    end

    class TooLarge < StandardError; end

    def self.attach_from_url(recipe, url, require_https: false)
      new(recipe, url.to_s.strip).attach(require_https:)
    end

    def initialize(recipe, url)
      @recipe = recipe
      @url = url
    end

    def attach(require_https:)
      return skip(:not_https) if require_https && !@url.match?(%r{\Ahttps://}i)
      return skip(:unsafe_url) unless RecipeImporters::UrlValidator.new(@url).validate.success?

      status, declared_type, body = download
      return skip(:fetch_failed) unless (200..299).cover?(status)
      return skip(:empty) if body.empty?

      content_type = Marcel::MimeType.for(StringIO.new(body), declared_type:)
      return skip(:not_an_image) unless TYPES.include?(content_type)

      @recipe.cover_image.attach(io: StringIO.new(body), filename:, content_type:)
      return skip(:not_an_image) if @recipe.errors[:cover_image].any?

      Outcome.new(status: :attached, reason: nil)
    rescue Faraday::TimeoutError
      skip(:timeout)
    rescue RecipeImporters::UrlValidator::BlockedRedirect
      skip(:unsafe_url)
    rescue TooLarge
      skip(:too_large)
    rescue Faraday::Error, URI::InvalidURIError, Addressable::URI::InvalidURIError
      skip(:fetch_failed)
    # A cover image is optional, so a storage failure must not fail the recipe
    # save or import that asked for it.
    rescue StandardError => error
      Rails.error.report(error, handled: true, context: { recipe_id: @recipe.id })
      skip(:fetch_failed)
    end

    private

    # Streams so an oversized body is abandoned at MAX_BYTES rather than read
    # whole. Redirect hops stream through the same callback, so only a 2xx
    # response's body is kept.
    def download
      body = +""
      response = client.get(@url) do |request|
        request.options.on_data = proc do |chunk, _received, env|
          next unless env.status.between?(200, 299)

          body << chunk
          raise TooLarge if body.bytesize > MAX_BYTES
        end
      end
      [ response.status, response.headers["content-type"].to_s.split(";").first.to_s.strip.downcase.presence, body ]
    end

    def client
      Faraday.new do |conn|
        conn.response :follow_redirects, limit: 3, callback: RecipeImporters::UrlValidator::REJECT_UNSAFE_REDIRECT
        conn.options.timeout = 10
        conn.options.open_timeout = 5
        conn.headers["User-Agent"] = USER_AGENT
      end
    end

    def filename
      File.basename(URI.parse(@url).path.to_s).presence || "cover-image"
    end

    def skip(reason)
      Rails.logger.info("[Recipes::CoverImage] Skipped cover image for recipe #{@recipe.id}: #{reason}")
      Outcome.new(status: :skipped, reason:)
    end
  end
end
