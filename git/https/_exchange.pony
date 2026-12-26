use "net"
use http = "http_client"
use git = ".."

actor _Exchange is http.HTTPClientConnectionActor
  var _http: http.HTTPClientConnection = http.HTTPClientConnection.none()
  var _request: (http.HTTPRequest val | None)
  let _expected: String
  let _limit: USize
  let _write: Bool
  var _done: {((String | Failure))} val
  var _body: String iso = recover iso String end
  var _dispatched: Bool = false
  var _finished: Bool = false

  new create(
    auth: TCPConnectAuth,
    ctx: SSLContext val,
    host: String,
    port: String,
    config: http.ClientConnectionConfig,
    request: http.HTTPRequest val,
    expected: String,
    write: Bool,
    done: {((String | Failure))} val)
  =>
    _request = request
    _expected = expected
    _limit = config.max_body_size
    _write = write
    _done = done
    _http = http.HTTPClientConnection.ssl(auth, ctx, host, port, this, config)

  fun ref _http_client_connection(): http.HTTPClientConnection => _http

  fun ref on_connected() =>
    match _request = None
    | let request: http.HTTPRequest val =>
      _dispatched = true
      if _http.send_request(request) isnt http.SendRequestOK then
        _finish(TransportError)
      end
    end

  fun ref on_response(response: http.Response val) =>
    if response.status != 200 then
      _finish(Status._create(response.status))
      return
    end
    var found = false
    var chunked = false
    for (name, value) in response.headers.values() do
      match name
      | "content-type" =>
        if found or (value.lower() != _expected) then
          _finish(TransportError)
          return
        end
        found = true
      | "content-encoding" =>
        _finish(TransportError)
        return
      | "transfer-encoding" =>
        if chunked or (value.lower() != "chunked") then
          _finish(TransportError)
          return
        end
        chunked = true
      end
    end
    if not found then _finish(TransportError) end

  fun ref on_body_chunk(data: Array[U8] val) =>
    if _finished then return end
    if data.size() > (_limit - _body.size()) then
      _finish(TransportError)
    else
      _body.append(data)
    end

  fun ref on_response_complete() =>
    let result: String = _body = recover iso String end
    _finish(result)

  fun ref on_closed() => _finish(TransportError)

  fun ref on_connection_failure(reason: ConnectionFailureReason) =>
    _finish(TransportError)

  fun ref on_parse_error(err: http.ParseError) => _finish(TransportError)

  fun ref _finish(result: (String | Status | TransportError)) =>
    // A close-delimited response can complete inside the close callback.
    if _finished then return end
    _finished = true
    // A completed exchange can retain credentials and cached objects.
    _request = None
    let done = _done = {(ignored: (String | Failure)) => None } val
    dispose()
    if _write and _dispatched then
      match result
      | let body: String => done(body)
      else done(git.UnknownOutcome)
      end
    else
      done(result)
    end
