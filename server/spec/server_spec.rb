# frozen_string_literal: true

require 'rack/test'
require 'rspec'
require 'rspec/temp_dir'

ENV['RACK_ENV'] = 'test'

require_relative '../server'

SHA256 = {
  testpassword: '9f735e0df9a1ddc702bf0a1a7b83033f9f7153a00c29de82cedadc9957289b05'
}.freeze

EXTENSION_ORIGIN = 'moz-extension://11112222-3333-4444-5555-666677778888'

BASE_TIME = Time.new(2025, 1, 1, 0, 0, 0.456789).utc
HALF_MICROSECOND = Rational(1, 2_000_000)
HALF_SECOND = Rational(1, 2)
CREATE_TEST_USER_QUERY = 'INSERT INTO users (username, password_sha256) VALUES ($1, $2);'
CREATE_TEST_NEWSLETTER_QUERY = 'INSERT INTO newsletters (id, title, author, source_id, source_mime_type, read, deleted, progress, created_at, updated_at, epub_updated_at, source_updated_at) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12);'
UPDATE_TEST_NEWSLETTER_UPDATED_AT = 'UPDATE newsletters SET updated_at = $1 WHERE id = $2;'
# the search vector is a generated column, so putting the text in is all the
# indexing a spec has to do
INDEX_TEST_NEWSLETTER_QUERY = 'INSERT INTO newsletter_texts (newsletter_id, text) VALUES ($1, $2);'

RSpec.describe 'Tribune Server' do
  include Rack::Test::Methods

  def app
    Server
  end

  before do
    DB_POOL.with { |conn| conn.exec('BEGIN') }
    CONFIG.server_accel = false
  end

  after do
    DB_POOL.with { |conn| conn.exec('ROLLBACK') }
  end

  # users
  def create_user(username = 'testuser', password_sha256 = SHA256[:testpassword])
    DB_POOL.with do |conn|
      conn.exec(CREATE_TEST_USER_QUERY, [username, password_sha256])
    end
  end

  # auth
  def get_auth_header(username = 'testuser')
    { 'HTTP_AUTHORIZATION' => "Bearer #{build_jwt(username, CONFIG.server_secret, 5)}" }
  end

  def get_expired_auth_header(username = 'testuser')
    { 'HTTP_AUTHORIZATION' => "Bearer #{build_jwt(username, CONFIG.server_secret, -5)}" }
  end

  def get_invalid_auth_header
    { 'HTTP_AUTHORIZATION' => 'Bearer blah' }
  end

  # newsletters
  def create_newsletter(id:, title: nil, author: nil, source_id: nil, source_mime_type: HTML_MIME_TYPE, read: false, deleted: false, progress: '', created_at: nil, updated_at: nil, epub_updated_at: nil, source_updated_at: nil)
    title ||= "t#{id}"
    author ||= "a#{id}"
    source_id ||= "si#{id}"
    created_at ||= BASE_TIME + id
    updated_at ||= BASE_TIME + id
    epub_updated_at ||= BASE_TIME + id
    source_updated_at ||= BASE_TIME + id
    DB_POOL.with do |conn|
      conn.exec(CREATE_TEST_NEWSLETTER_QUERY, [id, title, author, source_id, source_mime_type, read, deleted, progress,
                                               created_at.iso8601(6), updated_at.iso8601(6), epub_updated_at.iso8601(6),
                                               source_updated_at.iso8601(6)])
    end
  end

  # content search
  def index_newsletter(id, text)
    DB_POOL.with do |conn|
      conn.exec(INDEX_TEST_NEWSLETTER_QUERY, [id, text])
    end
  end

  describe 'cors' do
    def extension_origin_header(origin = EXTENSION_ORIGIN)
      { 'HTTP_ORIGIN' => origin }
    end

    it 'allows an extension origin on a normal request' do
      get '/users', {}, extension_origin_header
      expect(last_response).to be_ok
      expect(last_response.headers['Access-Control-Allow-Origin']).to eq(EXTENSION_ORIGIN)
      expect(last_response.headers['Vary']).to eq('Origin')
    end

    it 'allows a chrome extension origin too' do
      origin = 'chrome-extension://abcdefghijklmnop'
      get '/users', {}, extension_origin_header(origin)
      expect(last_response.headers['Access-Control-Allow-Origin']).to eq(origin)
    end

    it 'does not allow a web page origin' do
      get '/users', {}, extension_origin_header('https://evil.example.com')
      expect(last_response).to be_ok
      expect(last_response.headers['Access-Control-Allow-Origin']).to be_nil
    end

    it 'sends no cors headers without an origin' do
      get '/users'
      expect(last_response.headers['Access-Control-Allow-Origin']).to be_nil
    end

    # the halt happens after the before filter, so the browser still sees the
    # headers it needs to hand the 401 back to the extension instead of a cors error
    it 'allows an extension origin on an unauthorized response' do
      get '/auth', {}, extension_origin_header
      expect(last_response.status).to eq(401)
      expect(last_response.headers['Access-Control-Allow-Origin']).to eq(EXTENSION_ORIGIN)
    end

    it 'answers a preflight for an extension origin' do
      options '/auth', {}, extension_origin_header.merge(
        'HTTP_ACCESS_CONTROL_REQUEST_METHOD' => 'GET',
        'HTTP_ACCESS_CONTROL_REQUEST_HEADERS' => 'authorization'
      )
      expect(last_response.status).to eq(204)
      expect(last_response.headers['Access-Control-Allow-Origin']).to eq(EXTENSION_ORIGIN)
      expect(last_response.headers['Access-Control-Allow-Methods']).to include('POST')
      expect(last_response.headers['Access-Control-Allow-Headers']).to include('Authorization')
      expect(last_response.headers['Access-Control-Max-Age']).to eq('86400')
    end

    it 'answers a preflight for an upload' do
      options '/newsletters/raw', {}, extension_origin_header
      expect(last_response.status).to eq(204)
      expect(last_response.headers['Access-Control-Allow-Headers']).to include('Content-Type')
    end

    it 'does not answer a preflight for a web page origin' do
      options '/auth', {}, extension_origin_header('https://evil.example.com')
      expect(last_response.status).to eq(404)
      expect(last_response.headers['Access-Control-Allow-Origin']).to be_nil
    end
  end

  describe 'GET /users' do
    it 'returns that no users exists' do
      get '/users'
      expect(last_response).to be_ok
      expect(last_response.body).to eq('{"any":false}')
    end

    it 'greets a person' do
      create_user
      get '/users'
      expect(last_response.body).to eq('{"any":true}')
    end
  end

  describe 'POST /auth' do
    before do
      create_user
    end

    it 'returns 400 for no params' do
      post '/auth'
      expect(last_response.status).to eq(400)
    end

    it 'returns 400 for missing username' do
      post '/auth', { password: 'pass' }
      expect(last_response.status).to eq(400)
    end

    it 'returns 400 for missing password' do
      post '/auth', { username: 'user' }
      expect(last_response.status).to eq(400)
    end

    it 'returns 401 for invalid credentials' do
      post '/auth', { username: 'invaliduser', password: 'invalidpassword' }
      expect(last_response.status).to eq(401)
    end

    it 'returns 401 for invalid username' do
      post '/auth', { username: 'testuserx', password: 'testpassword' }
      expect(last_response.status).to eq(401)
    end

    it 'returns 401 for invalid password' do
      post '/auth', { username: 'testuser', password: 'testpasswordx' }
      expect(last_response.status).to eq(401)
    end

    it 'returns a jwt for valid username and password' do
      post '/auth', { username: 'testuser', password: 'testpassword' }
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      values = decode_jwt(body['jwt'], CONFIG.server_secret)
      expect(values[0]['username']).to eq('testuser')
      expect(values[1]['alg']).to eq(JWT_ALGO)
      expect(values[1]['exp']).to be > Time.now.to_i
    end
  end

  describe 'PUT /auth' do
    before do
      create_user
    end

    it 'returns an error if no auth header' do
      put '/auth'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      put '/auth', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      put '/auth', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns a new token if valid jwt' do
      auth_header = get_auth_header
      put '/auth', {}, auth_header
      expect(last_response).to be_ok

      body = JSON.parse(last_response.body)
      values = decode_jwt(body['jwt'], CONFIG.server_secret)
      expect(values[0]['username']).to eq('testuser')
      expect(values[1]['alg']).to eq(JWT_ALGO)
      expect(values[1]['exp']).to be > Time.now.to_i
    end
  end

  describe 'GET /auth' do
    before do
      create_user
    end

    it 'returns an error if no auth header' do
      get '/auth'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      get '/auth', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      get '/auth', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns the username if valid jwt' do
      auth_header = get_auth_header
      get '/auth', {}, auth_header
      expect(last_response).to be_ok

      body = JSON.parse(last_response.body)
      expect(body['username']).to eq('testuser')
    end
  end

  describe 'GET /newsletters' do
    before do
      create_user
    end

    def newsletters_after(timestamp, id)
      get '/newsletters', { after_timestamp: timestamp, after_id: id }, get_auth_header
      expect(last_response).to be_ok
      JSON.parse(last_response.body)['result']
    end

    def newsletters_before(timestamp, id)
      get '/newsletters', { before_timestamp: timestamp, before_id: id }, get_auth_header
      expect(last_response).to be_ok
      JSON.parse(last_response.body)['result']
    end

    it 'returns an error if no auth header' do
      get '/newsletters'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      get '/newsletters', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      get '/newsletters', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns nothing if the database is empty' do
      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok

      body = JSON.parse(last_response.body)
      expect(body).to eq('meta' => {}, 'result' => [])
    end

    it 'returns an item if it exists' do
      create_newsletter(id: 1)
      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok

      body = JSON.parse(last_response.body)
      expect(body['meta']).to eq({})
      expect(body['result'].size).to eq(1)

      item = body['result'][0]
      expect(item['id']).to eq(1)
      expect(item['title']).to eq('t1')
      expect(item['author']).to eq('a1')
      expect(item['source_id']).to eq('si1')
      expect(item['read']).to be(false)
      expect(item['deleted']).to be(false)
      expect(item['progress']).to eq('')
      expect(Time.parse(item['created_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME + 1)
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME + 1)
      expect(Time.parse(item['epub_updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME + 1)
      expect(Time.parse(item['source_updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME + 1)
    end

    it 'returns the source id, which is the page url for saved web pages' do
      create_newsletter(id: 1, source_id: 'https://example.com/post')
      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok

      item = JSON.parse(last_response.body)['result'][0]
      expect(item['source_id']).to eq('https://example.com/post')
    end

    it 'returns created_at in iso8601 with 6 digits of fractional seconds' do
      time = Time.utc(2025, 1, 1, 0, 0, 0)
      create_newsletter(id: 2, created_at: time)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok

      body = JSON.parse(last_response.body)
      expect(body['meta']).to eq({})
      expect(body['result'].size).to eq(1)

      item = body['result'][0]
      expect(item['id']).to eq(2)
      expect(item['created_at']).to eq('2025-01-01T00:00:00.000000Z')
    end

    it 'returns only the newest 100 items' do
      105.times do |i|
        create_newsletter(id: i + 1)
      end

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']).to eq({})
      expect(body['result'].size).to eq(100)
      expect(body['result'].map { _1['id'] }).to eq((6..105).to_a.reverse)
    end

    it 'validates after params if at least one is present' do
      get '/newsletters', { after_timestamp: BASE_TIME.iso8601(6) }, get_auth_header
      expect(last_response.status).to eq(400)

      get '/newsletters', { after_id: 1 }, get_auth_header
      expect(last_response.status).to eq(400)

      get '/newsletters', { after_timestamp: '', after_id: 1 }, get_auth_header
      expect(last_response.status).to eq(400)

      get '/newsletters', { after_timestamp: BASE_TIME.iso8601(6), after_id: '' }, get_auth_header
      expect(last_response.status).to eq(400)

      get '/newsletters', { after_timestamp: BASE_TIME.iso8601(6), after_id: '0' }, get_auth_header
      expect(last_response.status).to eq(400)

      get '/newsletters', { after_timestamp: BASE_TIME.iso8601(6), after_id: 0 }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'supports pagination with after' do
      5.times do |i|
        create_newsletter(id: i + 1)
      end

      get '/newsletters', { after_timestamp: BASE_TIME.iso8601(6), after_id: 1 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq(BASE_TIME.iso8601(6))
      expect(body['meta']['after_id']).to eq(1)
      expect(body['result'].map { _1['id'] }).to eq([1, 2, 3, 4, 5])

      get '/newsletters', { after_timestamp: (BASE_TIME + 0.99).iso8601(6), after_id: 1 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq((BASE_TIME + 0.99).iso8601(6))
      expect(body['meta']['after_id']).to eq(1)
      expect(body['result'].map { _1['id'] }).to eq([1, 2, 3, 4, 5])

      get '/newsletters', { after_timestamp: (BASE_TIME + 1).iso8601(6), after_id: 1 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq((BASE_TIME + 1).iso8601(6))
      expect(body['meta']['after_id']).to eq(1)
      expect(body['result'].map { _1['id'] }).to eq([2, 3, 4, 5])

      get '/newsletters', { after_timestamp: (BASE_TIME + 2).iso8601(6), after_id: 2 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq((BASE_TIME + 2).iso8601(6))
      expect(body['meta']['after_id']).to eq(2)
      expect(body['result'].map { _1['id'] }).to eq([3, 4, 5])

      get '/newsletters', { after_timestamp: (BASE_TIME + 3).iso8601(6), after_id: 3 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq((BASE_TIME + 3).iso8601(6))
      expect(body['meta']['after_id']).to eq(3)
      expect(body['result'].map { _1['id'] }).to eq([4, 5])

      get '/newsletters', { after_timestamp: (BASE_TIME + 4).iso8601(6), after_id: 4 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq((BASE_TIME + 4).iso8601(6))
      expect(body['meta']['after_id']).to eq(4)
      expect(body['result'].map { _1['id'] }).to eq([5])

      get '/newsletters', { after_timestamp: (BASE_TIME + 4.99).iso8601(6), after_id: 4 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq((BASE_TIME + 4.99).iso8601(6))
      expect(body['meta']['after_id']).to eq(4)
      expect(body['result'].map { _1['id'] }).to eq([5])

      get '/newsletters', { after_timestamp: (BASE_TIME + 5).iso8601(6), after_id: 5 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq((BASE_TIME + 5).iso8601(6))
      expect(body['meta']['after_id']).to eq(5)
      expect(body['result']).to eq([])
    end

    it 'answers after with the page immediately above the cursor' do
      257.times do |i|
        create_newsletter(id: i + 1)
      end

      get '/newsletters', { after_timestamp: BASE_TIME.iso8601(6), after_id: 1 }, get_auth_header
      expect(last_response).to be_ok
      expect(JSON.parse(last_response.body)['result'].map { _1['id'] }).to eq((1..100).to_a)
    end

    it 'pages upward with after over a library bigger than one page, skipping and repeating nothing' do
      257.times do |i|
        create_newsletter(id: i + 1)
      end

      pages = []
      seen = []
      timestamp = BASE_TIME.iso8601(6)
      id = 1
      loop do
        rows = newsletters_after(timestamp, id)
        pages << rows.map { _1['id'] }
        seen.concat(rows.map { _1['id'] })
        break if rows.size < 100

        timestamp = rows.last['updated_at']
        id = rows.last['id']
      end

      expect(pages).to eq([(1..100).to_a, (101..200).to_a, (201..257).to_a])
      expect(seen).to eq((1..257).to_a)
      expect(seen.uniq.size).to eq(seen.size)
    end

    it 'supports id tiebreakers with after' do
      100.times do |i|
        create_newsletter(id: i + 1, updated_at: BASE_TIME)
      end

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']).to eq({})
      expect(body['result'].map { _1['id'] }).to eq((1..100).to_a.reverse)

      5.times do |i|
        create_newsletter(id: i + 101, updated_at: BASE_TIME)
      end

      get '/newsletters', { after_timestamp: BASE_TIME.iso8601(6), after_id: 100 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq(BASE_TIME.iso8601(6))
      expect(body['meta']['after_id']).to eq(100)
      expect(body['result'].map { _1['id'] }).to eq((101..105).to_a)
    end

    it 'returns the item if the newest item got updated' do
      create_newsletter(id: 1, updated_at: BASE_TIME)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']).to eq({})
      expect(body['result'].size).to eq(1)

      get '/newsletters', { after_timestamp: BASE_TIME.iso8601(6), after_id: 1 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq(BASE_TIME.iso8601(6))
      expect(body['meta']['after_id']).to eq(1)
      expect(body['result'].size).to eq(0)

      DB_POOL.with do |conn|
        conn.exec_params(UPDATE_TEST_NEWSLETTER_UPDATED_AT, [(BASE_TIME + 0.1).iso8601(6), 1])
      end

      get '/newsletters', { after_timestamp: BASE_TIME.iso8601(6), after_id: 1 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['after_timestamp']).to eq(BASE_TIME.iso8601(6))
      expect(body['meta']['after_id']).to eq(1)
      expect(body['result'].size).to eq(1)
    end

    it 'validates before params if at least one is present' do
      get '/newsletters', { before_timestamp: BASE_TIME.iso8601(6) }, get_auth_header
      expect(last_response.status).to eq(400)

      get '/newsletters', { before_id: 1 }, get_auth_header
      expect(last_response.status).to eq(400)

      get '/newsletters', { before_timestamp: '', before_id: 1 }, get_auth_header
      expect(last_response.status).to eq(400)

      get '/newsletters', { before_timestamp: BASE_TIME.iso8601(6), before_id: '' }, get_auth_header
      expect(last_response.status).to eq(400)

      get '/newsletters', { before_timestamp: BASE_TIME.iso8601(6), before_id: '0' }, get_auth_header
      expect(last_response.status).to eq(400)

      get '/newsletters', { before_timestamp: BASE_TIME.iso8601(6), before_id: 0 }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'supports pagination with before' do
      5.times do |i|
        create_newsletter(id: i + 1)
      end

      get '/newsletters', { before_timestamp: (BASE_TIME + 6).iso8601(6), before_id: 6 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['before_timestamp']).to eq((BASE_TIME + 6).iso8601(6))
      expect(body['meta']['before_id']).to eq(6)
      expect(body['result'].map { _1['id'] }).to eq([5, 4, 3, 2, 1])

      get '/newsletters', { before_timestamp: (BASE_TIME + 5).iso8601(6), before_id: 5 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['before_timestamp']).to eq((BASE_TIME + 5).iso8601(6))
      expect(body['meta']['before_id']).to eq(5)
      expect(body['result'].map { _1['id'] }).to eq([4, 3, 2, 1])

      get '/newsletters', { before_timestamp: (BASE_TIME + 4).iso8601(6), before_id: 4 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['before_timestamp']).to eq((BASE_TIME + 4).iso8601(6))
      expect(body['meta']['before_id']).to eq(4)
      expect(body['result'].map { _1['id'] }).to eq([3, 2, 1])

      get '/newsletters', { before_timestamp: (BASE_TIME + 3).iso8601(6), before_id: 3 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['before_timestamp']).to eq((BASE_TIME + 3).iso8601(6))
      expect(body['meta']['before_id']).to eq(3)
      expect(body['result'].map { _1['id'] }).to eq([2, 1])

      get '/newsletters', { before_timestamp: (BASE_TIME + 2).iso8601(6), before_id: 2 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['before_timestamp']).to eq((BASE_TIME + 2).iso8601(6))
      expect(body['meta']['before_id']).to eq(2)
      expect(body['result'].map { _1['id'] }).to eq([1])

      get '/newsletters', { before_timestamp: (BASE_TIME + 1).iso8601(6), before_id: 1 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['before_timestamp']).to eq((BASE_TIME + 1).iso8601(6))
      expect(body['meta']['before_id']).to eq(1)
      expect(body['result']).to eq([])
    end

    it 'pages downward with before over a library bigger than one page, skipping and repeating nothing' do
      257.times do |i|
        create_newsletter(id: i + 1)
      end

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      first = JSON.parse(last_response.body)['result']

      pages = [first.map { _1['id'] }]
      seen = first.map { _1['id'] }
      rows = first
      while rows.size == 100
        rows = newsletters_before(rows.last['updated_at'], rows.last['id'])
        pages << rows.map { _1['id'] }
        seen.concat(rows.map { _1['id'] })
      end

      expect(pages).to eq([(158..257).to_a.reverse, (58..157).to_a.reverse, (1..57).to_a.reverse])
      expect(seen).to eq((1..257).to_a.reverse)
      expect(seen.uniq.size).to eq(seen.size)
    end

    it 'supports id tiebreakers with before' do
      105.times do |i|
        create_newsletter(id: i + 1, updated_at: BASE_TIME)
      end

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']).to eq({})
      expect(body['result'].map { _1['id'] }).to eq((6..105).to_a.reverse)

      get '/newsletters', { before_timestamp: BASE_TIME.iso8601(6), before_id: 6 }, get_auth_header
      expect(last_response).to be_ok
      body = JSON.parse(last_response.body)
      expect(body['meta']['before_timestamp']).to eq(BASE_TIME.iso8601(6))
      expect(body['meta']['before_id']).to eq(6)
      expect(body['result'].map { _1['id'] }).to eq((1..5).to_a.reverse)
    end
  end

  describe 'PUT /newsletters/:id/read' do
    before do
      create_user
      create_newsletter(id: 1, updated_at: BASE_TIME)
    end

    it 'returns an error if no auth header' do
      put '/newsletters/1/read'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      put '/newsletters/1/read', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      put '/newsletters/1/read', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if non-numeric id' do
      put '/newsletters/hi/read', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if too small id' do
      put '/newsletters/0/read', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if non-existant id' do
      put '/newsletters/2/read', {}, get_auth_header
      expect(last_response.status).to eq(404)
    end

    it 'sets read to true if id exists' do
      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(false)

      put '/newsletters/1/read', {}, get_auth_header
      expect(last_response.status).to eq(200)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_SECOND).of(Time.now.utc)
      expect(item['read']).to be(true)
    end

    it 'does not change the updated_at timestamp if already read' do
      create_newsletter(id: 2, updated_at: BASE_TIME, read: true)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(true)

      put '/newsletters/2/read', {}, get_auth_header
      expect(last_response).to be_ok

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(true)
    end

    it 'returns a 404 and does not change the updated_at timestamp if deleted' do
      create_newsletter(id: 2, updated_at: BASE_TIME, read: false, deleted: true)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(false)
      expect(item['deleted']).to be(true)

      put '/newsletters/2/read', {}, get_auth_header
      expect(last_response.status).to eq(404)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(false)
      expect(item['deleted']).to be(true)
    end
  end

  describe 'PUT /newsletters/:id/unread' do
    before do
      create_user
      create_newsletter(id: 1, updated_at: BASE_TIME, read: true)
    end

    it 'returns an error if no auth header' do
      put '/newsletters/1/unread'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      put '/newsletters/1/unread', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      put '/newsletters/1/unread', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if non-numeric id' do
      put '/newsletters/hi/unread', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if too small id' do
      put '/newsletters/0/unread', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if non-existant id' do
      put '/newsletters/2/unread', {}, get_auth_header
      expect(last_response.status).to eq(404)
    end

    it 'sets read to false if id exists' do
      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(true)

      put '/newsletters/1/unread', {}, get_auth_header
      expect(last_response.status).to eq(200)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_SECOND).of(Time.now.utc)
      expect(item['read']).to be(false)
    end

    it 'does not change the changed_at timestamp if already unread' do
      create_newsletter(id: 2, updated_at: BASE_TIME, read: false)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(false)

      put '/newsletters/2/unread', {}, get_auth_header
      expect(last_response).to be_ok

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(false)
    end

    it 'returns a 404 and not change the updated_at timestamp if deleted' do
      create_newsletter(id: 2, updated_at: BASE_TIME, read: true, deleted: true)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(true)
      expect(item['deleted']).to be(true)

      put '/newsletters/2/unread', {}, get_auth_header
      expect(last_response.status).to eq(404)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(true)
      expect(item['deleted']).to be(true)
    end
  end

  describe 'DELETE /newsletters/:id' do
    before do
      create_user
      create_newsletter(id: 1, updated_at: BASE_TIME)
    end

    it 'returns an error if no auth header' do
      delete '/newsletters/1'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      delete '/newsletters/1', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      delete '/newsletters/1', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if non-numeric id' do
      delete '/newsletters/hi', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if too small id' do
      delete '/newsletters/0', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if non-existant id' do
      delete '/newsletters/2', {}, get_auth_header
      expect(last_response.status).to eq(404)
    end

    it 'returns a 404 and not change the updated_at timestamp if already deleted' do
      create_newsletter(id: 2, updated_at: BASE_TIME, deleted: true)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['deleted']).to be(true)

      delete '/newsletters/2', {}, get_auth_header
      expect(last_response.status).to eq(404)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['deleted']).to be(true)
    end

    it 'sets deleted to true if id exists' do
      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['deleted']).to be(false)

      delete '/newsletters/1', {}, get_auth_header
      expect(last_response.status).to eq(200)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_SECOND).of(Time.now.utc)
      expect(item['deleted']).to be(true)
    end
  end

  describe 'PUT /newsletters/:id/progress' do
    before do
      create_user
      create_newsletter(id: 1, updated_at: BASE_TIME, read: true)
    end

    it 'returns an error if no auth header' do
      put '/newsletters/1/progress', { progress: '' }
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      put '/newsletters/1/progress', { progress: '' }, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      put '/newsletters/1/progress', { progress: '' }, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if non-numeric id' do
      put '/newsletters/hi/progress', { progress: '' }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if too small id' do
      put '/newsletters/0/progress', { progress: '' }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if non-existant id' do
      put '/newsletters/2/progress', { progress: '' }, get_auth_header
      expect(last_response.status).to eq(404)
    end

    it 'returns an error if progress param not set' do
      put '/newsletters/1/progress', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'updates progress value if id exists' do
      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['progress']).to eq('')

      put '/newsletters/1/progress', { progress: 'hi' }, get_auth_header
      expect(last_response.status).to eq(200)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_SECOND).of(Time.now.utc)
      expect(item['progress']).to eq('hi')
    end

    it 'does not change the changed_at timestamp if new value is the same' do
      create_newsletter(id: 2, updated_at: BASE_TIME, read: false)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(false)

      put '/newsletters/2/progress', { progress: '' }, get_auth_header
      expect(last_response).to be_ok

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(false)
    end

    it 'returns a 404 and not change the updated_at timestamp if deleted' do
      create_newsletter(id: 2, updated_at: BASE_TIME, read: true, deleted: true)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(true)
      expect(item['deleted']).to be(true)

      put '/newsletters/2/progress', { progress: '' }, get_auth_header
      expect(last_response.status).to eq(404)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['updated_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(item['read']).to be(true)
      expect(item['deleted']).to be(true)
    end
  end

  describe 'POST /newsletters' do
    include_context 'uses temp dir'

    let(:html_file_path) do
      File.join(temp_dir, 'test_newsletter.html').tap do |path|
        File.write(path, 'html html html')
      end
    end

    let(:html_file) do
      Rack::Test::UploadedFile.new(html_file_path, HTML_MIME_TYPE)
    end

    let(:pdf_file_path) do
      File.join(temp_dir, 'test_newsletter.pdf').tap do |path|
        File.write(path, 'pdf pdf pdf')
      end
    end

    let(:pdf_file) do
      Rack::Test::UploadedFile.new(pdf_file_path, PDF_MIME_TYPE)
    end

    let(:epub_file_path) do
      File.join(temp_dir, 'test_newsletter.epub').tap do |path|
        File.write(path, 'epub epub epub')
      end
    end

    let(:epub_file) do
      Rack::Test::UploadedFile.new(epub_file_path, EPUB_MIME_TYPE)
    end

    let(:metadata) do
      { 'title' => 'Test Title', 'author' => 'Test Author', 'source_id' => 'email:123' }
    end

    let(:metadata_file) do
      Rack::Test::UploadedFile.new(
        StringIO.new(JSON.generate(metadata)),
        'application/json',
        original_filename: 'metadata.json'
      )
    end

    before do
      create_user
      CONFIG.newsletters_dir = temp_dir
    end

    it 'returns an error if no auth header' do
      post '/newsletters'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      post '/newsletters', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      post '/newsletters', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if there is no source file' do
      post '/newsletters', {
        metadata: metadata_file,
        epub_file: epub_file
      }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if the source file is the wrong type' do
      post '/newsletters', {
        metadata: metadata_file,
        source_file: epub_file,
        epub_file: html_file
      }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if there is no epub file' do
      post '/newsletters', {
        metadata: metadata_file,
        source_file: html_file
      }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if the epub file is the wrong type' do
      post '/newsletters', {
        metadata: metadata_file,
        source_file: html_file,
        epub_file: pdf_file
      }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if there is no metadata' do
      post '/newsletters', {
        source_file: html_file,
        epub_file: epub_file
      }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if metadata is not valid json' do
      post '/newsletters', {
        metadata: Rack::Test::UploadedFile.new(
          StringIO.new('{{{{{'),
          'application/json',
          original_filename: 'metadata.json'
        ),
        source_file: html_file,
        epub_file: epub_file
      }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if metadata.title is not valid' do
      metadata['title'] = nil
      post '/newsletters', {
        metadata: metadata_file,
        source_file: html_file,
        epub_file: epub_file
      }, get_auth_header
      expect(last_response.status).to eq(400)

      metadata['title'] = ''
      post '/newsletters', {
        metadata: metadata_file,
        source_file: html_file,
        epub_file: epub_file
      }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if metadata.author is not valid' do
      metadata['author'] = nil
      post '/newsletters', {
        metadata: metadata_file,
        source_file: html_file,
        epub_file: epub_file
      }, get_auth_header
      expect(last_response.status).to eq(400)

      metadata['author'] = ''
      post '/newsletters', {
        metadata: metadata_file,
        source_file: html_file,
        epub_file: epub_file
      }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'creates a database entry and move the file into place' do
      post '/newsletters', {
        metadata: metadata_file,
        source_file: html_file,
        epub_file: epub_file
      }, get_auth_header
      expect(last_response).to be_ok

      id = JSON.parse(last_response.body)['id']
      copied_path = File.join(temp_dir, "#{id}.html")
      expect(File).to exist(copied_path)
      expect(File.read(copied_path)).to eq('html html html')
      copied_path = File.join(temp_dir, "#{id}.epub")
      expect(File).to exist(copied_path)
      expect(File.read(copied_path)).to eq('epub epub epub')

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['created_at'])).to be_within(HALF_SECOND).of(Time.now)
      expect(Time.parse(item['updated_at'])).to be_within(HALF_SECOND).of(Time.now)
      expect(item['title']).to eq(metadata['title'])
      expect(item['author']).to eq(metadata['author'])
      expect(item['source_mime_type']).to eq(HTML_MIME_TYPE)
      expect(item['read']).to be(false)
      expect(item['deleted']).to be(false)
    end

    it 'creates a database entry with a creation time if specified' do
      metadata['created_at'] = BASE_TIME.iso8601(6)
      post '/newsletters', {
        metadata: metadata_file,
        source_file: pdf_file,
        epub_file: epub_file
      }, get_auth_header
      expect(last_response).to be_ok

      id = JSON.parse(last_response.body)['id']
      copied_path = File.join(temp_dir, "#{id}.pdf")
      expect(File).to exist(copied_path)
      expect(File.read(copied_path)).to eq('pdf pdf pdf')
      copied_path = File.join(temp_dir, "#{id}.epub")
      expect(File).to exist(copied_path)
      expect(File.read(copied_path)).to eq('epub epub epub')

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['created_at'])).to be_within(HALF_MICROSECOND).of(BASE_TIME)
      expect(Time.parse(item['updated_at'])).to be_within(HALF_SECOND).of(Time.now)
      expect(item['title']).to eq(metadata['title'])
      expect(item['author']).to eq(metadata['author'])
      expect(item['source_mime_type']).to eq(PDF_MIME_TYPE)
      expect(item['read']).to be(false)
      expect(item['deleted']).to be(false)
    end
  end

  describe 'GET /newsletters/:id/source' do
    include_context 'uses temp dir'

    before do
      create_user
      create_newsletter(id: 1, updated_at: BASE_TIME, read: true)
      CONFIG.newsletters_dir = temp_dir
    end

    it 'returns an error if no auth header' do
      get '/newsletters/1/source'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      get '/newsletters/1/source', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      get '/newsletters/1/source', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if non-numeric id' do
      get '/newsletters/hi/source', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if too small id' do
      get '/newsletters/0/source', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if non-existant id' do
      get '/newsletters/2/source', {}, get_auth_header
      expect(last_response.status).to eq(404)
    end

    it 'returns an error if the file does not exist' do
      get '/newsletters/1/source', {}, get_auth_header
      expect(last_response.status).to eq(500)
    end

    it 'returns the file contents' do
      File.write(File.join(temp_dir, '1.html'), 'test test test')

      get '/newsletters/1/source', {}, get_auth_header
      expect(last_response).to be_ok
      expect(last_response.body).to eq('test test test')
    end

    it 'returns the a redirect if server_accel is on' do
      CONFIG.server_accel = true
      File.write(File.join(temp_dir, '1.html'), 'test test test')

      get '/newsletters/1/source', {}, get_auth_header
      expect(last_response.headers['Content-Type']).to start_with('text/html')
      expect(last_response.headers['X-Accel-Redirect']).to eq('/accel/newsletters/1.html')
    end
  end

  describe 'GET /newsletters/:id/epub' do
    include_context 'uses temp dir'

    before do
      create_user
      create_newsletter(id: 1, updated_at: BASE_TIME, read: true)
      CONFIG.newsletters_dir = temp_dir
    end

    it 'returns an error if no auth header' do
      get '/newsletters/1/epub'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      get '/newsletters/1/epub', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      get '/newsletters/1/epub', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if non-numeric id' do
      get '/newsletters/hi/epub', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if too small id' do
      get '/newsletters/0/epub', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if non-existant id' do
      get '/newsletters/2/epub', {}, get_auth_header
      expect(last_response.status).to eq(404)
    end

    it 'returns an error if the file does not exist' do
      get '/newsletters/1/epub', {}, get_auth_header
      expect(last_response.status).to eq(500)
    end

    it 'returns the file contents' do
      File.write(File.join(temp_dir, '1.epub'), 'test test test')

      get '/newsletters/1/epub', {}, get_auth_header
      expect(last_response).to be_ok
      expect(last_response.body).to eq('test test test')
    end
  end

  describe 'PUT /newsletters/:id/epub' do
    include_context 'uses temp dir'

    let(:epub_file_path) do
      File.join(temp_dir, 'test_newsletter.epub').tap do |path|
        File.write(path, 'epub epub epub')
      end
    end

    let(:epub_file) do
      Rack::Test::UploadedFile.new(epub_file_path, EPUB_MIME_TYPE)
    end

    let(:html_file_path) do
      File.join(temp_dir, 'test_newsletter.html').tap do |path|
        File.write(path, 'html html html')
      end
    end

    let(:html_file) do
      Rack::Test::UploadedFile.new(html_file_path, HTML_MIME_TYPE)
    end

    before do
      create_user
      create_newsletter(id: 1, source_id: 'si1', updated_at: BASE_TIME, epub_updated_at: BASE_TIME, source_updated_at: BASE_TIME, read: true, progress: 'hi')
      CONFIG.newsletters_dir = temp_dir
    end

    it 'returns an error if no auth header' do
      put '/newsletters/si1/epub'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      put '/newsletters/si1/epub', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      put '/newsletters/si1/epub', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if missing epub file' do
      put '/newsletters/si1/epub', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if epub file has wrong mime' do
      put '/newsletters/si1/epub', { epub_file: html_file }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if non-existant id' do
      put '/newsletters/si2/epub', { epub_file: epub_file }, get_auth_header
      expect(last_response.status).to eq(404)
    end

    it 'updates the file contents, updated_at timestamps and clears the progress' do
      put '/newsletters/si1/epub', { epub_file: epub_file }, get_auth_header
      expect(last_response).to be_ok

      copied_path = File.join(temp_dir, '1.epub')
      expect(File).to exist(copied_path)
      expect(File.read(copied_path)).to eq('epub epub epub')

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(Time.parse(item['source_updated_at'])).to be_within(HALF_SECOND).of(BASE_TIME)
      expect(Time.parse(item['epub_updated_at'])).to be_within(HALF_SECOND).of(Time.now)
      expect(Time.parse(item['updated_at'])).to be_within(HALF_SECOND).of(Time.now)
      expect(item['progress']).to eq('')
    end

    it 'marks as unread and undeleted' do
      create_newsletter(id: 2, source_id: 'si2', updated_at: BASE_TIME, epub_updated_at: BASE_TIME, read: true, deleted: true)

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(item['id']).to eq(2)
      expect(item['read']).to be(true)
      expect(item['deleted']).to be(true)

      put '/newsletters/si2/epub', { epub_file: epub_file }, get_auth_header
      expect(last_response).to be_ok

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(item['id']).to eq(2)
      expect(item['read']).to be(false)
      expect(item['deleted']).to be(false)
    end
  end

  describe 'POST /newsletters/raw' do
    include_context 'uses temp dir'

    before do
      create_user
      CONFIG.newsletters_dir = temp_dir
      allow(ExtractArticleJob).to receive(:enqueue)
    end

    def enqueued_images
      args = nil
      expect(ExtractArticleJob).to have_received(:enqueue) { |kwargs| args = kwargs }
      args[:images]
    end

    let(:pdf_file_path) do
      File.join(temp_dir, 'test_newsletter.pdf').tap do |path|
        File.write(path, 'pdf pdf pdf')
      end
    end

    let(:pdf_file) do
      Rack::Test::UploadedFile.new(pdf_file_path, PDF_MIME_TYPE)
    end

    let(:html_file_path) do
      File.join(temp_dir, 'test_newsletter.html').tap do |path|
        File.write(path, 'html html html')
      end
    end

    let(:html_file) do
      Rack::Test::UploadedFile.new(html_file_path, HTML_MIME_TYPE)
    end

    let(:metadata) do
      { 'url' => 'http://example.com/article' }
    end

    let(:metadata_file) do
      Rack::Test::UploadedFile.new(
        StringIO.new(JSON.generate(metadata)),
        'application/json',
        original_filename: 'metadata.json'
      )
    end

    let(:png_file) do
      Rack::Test::UploadedFile.new(
        StringIO.new('this is a png'),
        'image/png',
        original_filename: 'image_0'
      )
    end

    it 'returns an error if no auth header' do
      post '/newsletters/raw'
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      post '/newsletters/raw', {}, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      post '/newsletters/raw', {}, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if missing source file' do
      post '/newsletters/raw', { metadata: metadata_file }, get_auth_header
      puts last_response.inspect
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if missing metadata file' do
      post '/newsletters/raw', { raw_source_file: html_file }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if metadata is not valid json' do
      post '/newsletters/raw', {
        metadata: Rack::Test::UploadedFile.new(
          StringIO.new('{{{{{'),
          'application/json',
          original_filename: 'metadata.json'
        ),
        raw_source_file: html_file
      }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if metadata is missing the url' do
      metadata['url'] = nil
      post '/newsletters/raw', {
        metadata: metadata_file,
        raw_source_file: html_file
      }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if the source file has wrong mime' do
      post '/newsletters/raw', { metadata: metadata_file, raw_source_file: pdf_file }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'stores the page & queues the extraction' do
      post '/newsletters/raw', { metadata: metadata_file, raw_source_file: html_file }, get_auth_header
      expect(last_response).to be_ok
      id = JSON.parse(last_response.body)['id']

      source_path = File.join(temp_dir, "#{id}.html")
      expect(File).to exist(source_path)
      expect(File.read(source_path)).to eq('html html html')

      expect(ExtractArticleJob).to have_received(:enqueue).with(
        newsletter_id: id, url: metadata['url'], images: [],
        paths: { source: source_path, epub: File.join(temp_dir, "#{id}.epub"),
                 images_dir: File.join(temp_dir, 'images', id.to_s) }
      )
    end

    # the job fills the real ones in, but the row has to exist & be listable
    # before it runs, and the title column is not null
    it 'titles the newsletter with its url until the job has extracted one' do
      post '/newsletters/raw', { metadata: metadata_file, raw_source_file: html_file }, get_auth_header
      expect(last_response).to be_ok
      id = JSON.parse(last_response.body)['id']

      get '/newsletters', {}, get_auth_header
      expect(last_response).to be_ok
      item = JSON.parse(last_response.body)['result'][0]
      expect(item['id']).to eq(id)
      expect(item['title']).to eq(metadata['url'])
      expect(item['author']).to eq('')
      expect(item['source_mime_type']).to eq(HTML_MIME_TYPE)
      expect(item['read']).to be(false)
      expect(item['deleted']).to be(false)
      expect(Time.parse(item['created_at'])).to be_within(HALF_SECOND).of(Time.now)
      expect(Time.parse(item['updated_at'])).to be_within(HALF_SECOND).of(Time.now)
      expect(Time.parse(item['source_updated_at'])).to be_within(HALF_SECOND).of(Time.now)
    end

    it 'updates the source & requeues if the url exists already' do
      create_newsletter(id: 1, source_id: metadata['url'], created_at: BASE_TIME, updated_at: BASE_TIME, epub_updated_at: BASE_TIME, source_updated_at: BASE_TIME, read: true, deleted: true)

      post '/newsletters/raw', { metadata: metadata_file, raw_source_file: html_file }, get_auth_header
      expect(last_response).to be_ok
      id = JSON.parse(last_response.body)['id']
      expect(id).to eq(1)

      source_path = File.join(temp_dir, '1.html')
      expect(File.read(source_path)).to eq('html html html')
      expect(ExtractArticleJob).to have_received(:enqueue).with(hash_including(newsletter_id: 1))

      get '/newsletters', {}, get_auth_header
      item = JSON.parse(last_response.body)['result'][0]
      expect(item['id']).to eq(1)
      # the title, author, read & deleted flags stay put until the job has run
      expect(item['title']).to eq('t1')
      expect(item['read']).to be(true)
      expect(item['deleted']).to be(true)
      expect(Time.parse(item['created_at'])).to be_within(HALF_SECOND).of(BASE_TIME)
      expect(Time.parse(item['epub_updated_at'])).to be_within(HALF_SECOND).of(BASE_TIME)
      expect(Time.parse(item['updated_at'])).to be_within(HALF_SECOND).of(Time.now)
      expect(Time.parse(item['source_updated_at'])).to be_within(HALF_SECOND).of(Time.now)
    end

    it 'returns an error if the url is already stored under another mime type' do
      create_newsletter(id: 1, source_id: metadata['url'], source_mime_type: PDF_MIME_TYPE)

      post '/newsletters/raw', { metadata: metadata_file, raw_source_file: html_file }, get_auth_header
      expect(last_response.status).to eq(409)
      expect(ExtractArticleJob).not_to have_received(:enqueue)
    end

    # rack throws the uploads away the moment the request is over, so the job
    # gets copies rather than the tempfiles themselves
    it 'keeps the uploaded images somewhere the job can still read them' do
      metadata['images'] = [{ 'field' => 'image_0', 'src' => 'http://example.com/img.png' }]

      post '/newsletters/raw', {
        'metadata' => metadata_file,
        'raw_source_file' => html_file,
        'image_0' => png_file
      }, get_auth_header
      expect(last_response).to be_ok
      id = JSON.parse(last_response.body)['id']

      images = enqueued_images
      expect(images.length).to eq(1)
      expect(images[0][:src]).to eq('http://example.com/img.png')
      expect(images[0][:type]).to eq('image/png')
      expect(images[0][:path]).to start_with(File.join(temp_dir, 'images', id.to_s))
      expect(File.read(images[0][:path])).to eq('this is a png')
    end

    it 'ignores image entries that have no matching upload' do
      metadata['images'] = [
        { 'field' => 'image_0', 'src' => 'http://example.com/missing.png' },
        { 'field' => 'metadata', 'src' => 'http://example.com/notanimage.png' },
        { 'field' => 'image_1' },
        'nonsense'
      ]

      post '/newsletters/raw', { metadata: metadata_file, raw_source_file: html_file }, get_auth_header
      expect(last_response).to be_ok
      expect(enqueued_images).to eq([])
    end
  end

  describe 'GET /search' do
    before do
      create_user
    end

    def padding(times = 5)
      'padding words to give the document some length. ' * times
    end

    # padded on both sides so an excerpt has somewhere to move to & a match is
    # never simply the whole document
    def create_indexed_newsletter(id, text, **attributes)
      create_newsletter(id: id, **attributes)
      index_newsletter(id, "#{padding}#{text} #{padding}")
    end

    def search(query)
      get '/search', { query: query }, get_auth_header
      expect(last_response).to be_ok
      JSON.parse(last_response.body)['result']
    end

    def search_ids(query)
      search(query).map { |row| row['id'] }
    end

    it 'returns an error if no auth header' do
      get '/search', { query: 'hydroelectric' }
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if expired jwt' do
      get '/search', { query: 'hydroelectric' }, get_expired_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if invalid jwt' do
      get '/search', { query: 'hydroelectric' }, get_invalid_auth_header
      expect(last_response.status).to eq(401)
    end

    it 'returns an error if no query is given' do
      get '/search', {}, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns an error if the query is blank' do
      get '/search', { query: '   ' }, get_auth_header
      expect(last_response.status).to eq(400)
    end

    it 'returns the newsletters whose text matches' do
      create_indexed_newsletter(1, 'a treatise on hydroelectric dams.')
      create_indexed_newsletter(2, 'a recipe for sourdough bread.')

      expect(search_ids('hydroelectric')).to eq([1])
    end

    it 'returns nothing when nothing matches' do
      create_indexed_newsletter(1, 'a treatise on hydroelectric dams.')

      expect(search('sourdough')).to eq([])
    end

    it 'returns nothing when the library has never been indexed' do
      create_newsletter(id: 1, title: 'hydroelectric dams')

      expect(search('hydroelectric')).to eq([])
    end

    # the better match here is the older of the two, so passing this cannot be
    # the recency tie-break in disguise
    it 'returns the best match first' do
      create_indexed_newsletter(1, 'dams, dams and more dams. an article about dams, built on dams.')
      create_indexed_newsletter(2, 'a passing mention of dams in an article about something else.')

      results = search('dams')
      expect(results.map { |row| row['id'] }).to eq([1, 2])
      expect(results[0]['rank']).to be > results[1]['rank']
    end

    it 'puts the more recent newsletter first when two match equally well' do
      create_indexed_newsletter(1, 'a treatise on hydroelectric dams.')
      create_indexed_newsletter(2, 'a treatise on hydroelectric dams.')

      results = search('hydroelectric')
      expect(results.map { |row| row['id'] }).to eq([2, 1])
      expect(results[0]['rank']).to eq(results[1]['rank'])
    end

    # clients join the ids against their own library, so anything the server
    # said about a newsletter's state could only contradict them
    it 'returns an id, a rank and one excerpt, and nothing about the newsletter' do
      create_indexed_newsletter(1, 'a treatise on hydroelectric dams.', title: 'Dams', author: 'Jane Author',
                                                                        read: true, progress: '0.5000')

      results = search('hydroelectric')
      expect(results.size).to eq(1)
      expect(results[0].keys).to contain_exactly('id', 'rank', 'excerpt')
      expect(results[0]['id']).to eq(1)
      expect(results[0]['rank']).to be_positive
    end

    it 'returns an excerpt of the passage that matched, as plain text' do
      create_newsletter(id: 1)
      index_newsletter(1, "the opening sentence mentions marmalade. #{padding(40)} a treatise on hydroelectric dams. #{padding(40)}")

      excerpt = search('hydroelectric')[0]['excerpt']
      expect(excerpt).to include('hydroelectric dams')
      expect(excerpt).not_to include('marmalade')
      expect(excerpt).not_to include('<b>')
      expect(excerpt.split.size).to be <= 45
    end

    it 'returns a newsletter the reader has already read' do
      create_indexed_newsletter(1, 'a treatise on hydroelectric dams.', read: true)

      expect(search_ids('hydroelectric')).to eq([1])
    end

    it 'never returns a deleted newsletter' do
      create_indexed_newsletter(1, 'a treatise on hydroelectric dams.', deleted: true)

      expect(search('hydroelectric')).to eq([])
    end

    it 'requires a quoted phrase exactly' do
      create_indexed_newsletter(1, 'a treatise on hydroelectric dams.')
      create_indexed_newsletter(2, 'hydroelectric power, and separately, beaver dams.')

      expect(search_ids('"hydroelectric dams"')).to eq([1])
      expect(search_ids('hydroelectric dams')).to contain_exactly(1, 2)
    end

    it 'excludes a word prefixed with a minus' do
      create_indexed_newsletter(1, 'hydroelectric dams and the silting of reservoirs.')
      create_indexed_newsletter(2, 'hydroelectric dams and nothing else at all.')

      expect(search_ids('dams -silting')).to eq([2])
    end

    # postgres ranks any query carrying an exclusion at 1e-20, so without the
    # exclusion being stripped before ranking the better match here would lose
    # to the newer one on the tie-break
    it 'still ranks the best match first when a word is excluded' do
      create_indexed_newsletter(1, 'dams, dams and more dams. an article about dams, built on dams.')
      create_indexed_newsletter(2, 'a passing mention of dams in an article about something else.')

      results = search('dams -silting')
      expect(results.map { |row| row['id'] }).to eq([1, 2])
      expect(results[0]['rank']).to be > results[1]['rank']
    end

    # nothing positive was asked for, so there is nothing to rank on & the
    # newest comes first
    it 'returns everything that lacks the word when the query is only an exclusion' do
      create_indexed_newsletter(1, 'hydroelectric dams and nothing else at all.')
      create_indexed_newsletter(2, 'hydroelectric dams and the silting of reservoirs.')
      create_indexed_newsletter(3, 'a recipe for sourdough bread.')

      results = search('-silting')
      expect(results.map { |row| row['id'] }).to eq([3, 1])
      expect(results.map { |row| row['rank'] }).to all(eq(0))
    end

    it 'runs a query full of stray punctuation rather than erroring' do
      create_indexed_newsletter(1, 'a treatise on hydroelectric dams.')

      expect(search_ids('what?! ((( dams <-> :: !')).to eq([1])
    end

    it 'finds a newsletter that used another form of the word' do
      create_indexed_newsletter(1, 'the borrower defaulted on the loan.')

      expect(search_ids('defaulting')).to eq([1])
    end

    it 'returns no more than fifty results' do
      (1..60).each { |id| create_indexed_newsletter(id, 'a treatise on hydroelectric dams.') }

      results = search('hydroelectric')
      expect(results.size).to eq(50)
      # every one of them matches equally well, so the fifty that come back are
      # the fifty most recent
      expect(results.map { |row| row['id'] }).to eq((11..60).to_a.reverse)
    end
  end
end
