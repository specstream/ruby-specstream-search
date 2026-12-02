# frozen_string_literal: true

# SpecStream, the live web data engine, from Ruby. Standard library only (net/http, json), Ruby 2.7+.
#
#   client = SpecStream::Client.new                      # reads SPECSTREAM_API_KEY
#   client.web_search("EU AI Act guidance")              # GET  /v1/web-search, fast tier
#   client.extract(["https://..."])                      # POST /v1/extract, Markdown
#   client.google_cse("best crm")                        # GET  /customsearch/v1, Google's JSON
#   client.tavily("best crm")                            # POST /tavily/search, Tavily's JSON
#   client.exa("best crm")                               # POST /exa/search, Exa's JSON
#   client.find_lists("hospitals texas")                 # no key: ready data lists
#   client.sample("/data/hospitals")                     # no key: the 10 newest rows of a list
require "json"
require "net/http"
require "uri"

module SpecStream
  BASE_URL = "https://api.specstream.ai"
  USER_AGENT = "ruby-specstream-search/1.0"

  # A reply outside 2xx; body is the reply in that route's own error shape.
  class Error < StandardError
    attr_reader :status, :body

    def initialize(status, body)
      @status = status
      @body = body
      super("HTTP #{status}: #{body.to_s[0, 300]}")
    end
  end

  class Client
    attr_reader :api_key, :base_url

    def initialize(api_key: ENV["SPECSTREAM_API_KEY"], base_url: BASE_URL, timeout: 90)
      @api_key = api_key.to_s.empty? ? nil : api_key
      @base_url = base_url
      @timeout = timeout
    end

    # GET /v1/web-search on the fast tier: $1 per 1,000 searches. Returns data with "sources".
    def web_search(q, num: 10)
      call(:get, "/v1/web-search", { q: q, num: num, speed: "fast" }, bearer)["data"]
    end

    # POST /v1/extract: the main text of 1 to 20 pages as Markdown, $0.80 per 1,000 pages.
    def extract(urls, query: nil)
      body = { urls: Array(urls).first(20), format: "markdown" }
      body[:query] = query if query
      call(:post, "/v1/extract", nil, bearer, body)["data"]["results"]
    end

    # Google Custom Search JSON API request and reply ("items"). Google ends its API on January 1, 2027.
    def google_cse(q, num: 10)
      call(:get, "/customsearch/v1", { key: key!, q: q, num: num })
    end

    # Bing Web Search API v7 request and reply ("webPages" => "value").
    def bing(q, count: 10)
      call(:get, "/v7.0/search", { q: q, count: count }, { "Ocp-Apim-Subscription-Key" => key! })
    end

    # Tavily /search request and reply ("results").
    def tavily(q, max_results: 5)
      call(:post, "/tavily/search", nil, bearer, { query: q, max_results: max_results })
    end

    # Exa /search request and reply ("results").
    def exa(q, num_results: 10)
      call(:post, "/exa/search", nil, { "x-api-key" => key! }, { query: q, numResults: num_results })
    end

    # Every drop-in API, live. No key, nothing charged.
    def dialects
      call(:get, "/v1/search-dialects")["data"]["dialects"]
    end

    # Ready data lists whose title matches q, largest first. No key, nothing charged.
    def find_lists(q, limit: 10)
      call(:get, "/v1/data/lists/search", { q: q, limit: limit })["lists"]
    end

    # Title, rows, columns and period of one list. No key, nothing charged.
    def describe(page)
      call(:get, "/v1/data/lists", { page: page })
    end

    # The 10 newest rows of one list as hashes. No key, nothing charged.
    def sample(page)
      reply = call(:get, "/v1/data/lists/sample", { page: page })
      columns = reply["columns"] || []
      (reply["rows"] || []).map do |row|
        row = columns.zip(row).to_h if row.is_a?(Array)
        row.reject { |k, _| k.start_with?("_") }
      end
    end

    private

    def key!
      api_key || raise(Error.new(401, "Set SPECSTREAM_API_KEY. Create a key under Agents & API at https://specstream.ai/workspace"))
    end

    def bearer
      { "Authorization" => "Bearer #{key!}" }
    end

    def call(method, path, params = nil, headers = {}, body = nil)
      uri = URI(base_url + path)
      uri.query = URI.encode_www_form(params.compact) if params
      request = method == :post ? Net::HTTP::Post.new(uri) : Net::HTTP::Get.new(uri)
      request["Accept"] = "application/json"
      request["User-Agent"] = USER_AGENT
      headers.each { |k, v| request[k] = v }
      if body
        request["Content-Type"] = "application/json"
        request.body = JSON.generate(body)
      end
      reply = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                                  open_timeout: 15, read_timeout: @timeout) do |http|
        http.request(request)
      end
      raise Error.new(reply.code.to_i, reply.body) unless reply.is_a?(Net::HTTPSuccess)

      JSON.parse(reply.body)
    end
  end
end
