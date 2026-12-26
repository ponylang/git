use "files"
use "net"
use http = "http_client"
use git = ".."

type Failure is (git.GitError | Status | TransportError)
  """
  A Git failure, HTTP status or transport failure.
  """

class val Status
  """
  The HTTP server returned a status other than 200.
  """
  let code: U16

  new val _create(code': U16) => code = code'

  fun string(): String =>
    """
    Return the HTTP status code without the response body.
    """
    "HTTP " + code.string()

primitive TransportError
  """
  A connection, TLS or HTTP framing or media type error.
  """
  fun string(): String =>
    """
    A diagnostic without endpoint or server data.
    """
    "The HTTPS exchange failed."

class val Basic
  """
  HTTP Basic credentials for a trusted endpoint.
  """
  let _value: String

  new val create(username: String, password: String) ? =>
    """
    Supply raw values without control bytes. The username cannot contain
    colons. The password may contain colons.
    """
    if username.contains(":") then error end
    for field in [username; password].values() do
      for c in field.values() do
        if (c < 32) or (c == 127) then error end
      end
    end
    (_, _value) = http.BasicAuth(username, password)

  fun _header(): String => _value

type _AllResult is ((git.FetchAll, String) | Failure)

class val Server
  """
  One trusted Git repository over HTTPS. Each exchange uses a new connection.
  The callback runs once on a network actor. Send the result to your actor.
  The client does not follow redirects or retry requests.
  """
  let _auth: TCPConnectAuth
  let _ctx: SSLContext val
  let _host: String
  let _path: String
  let _port: String
  let _basic: (Basic | None)
  let _idle: IdleTimeout
  let _connect: ConnectionTimeout

  new val create(
    auth: TCPConnectAuth,
    host: String,
    path: String,
    port: U16 = 443,
    credentials: (Basic | None) = None,
    idle_ms: U64 = 60_000,
    roots: (FilePath | None) = None)
    ?
  =>
    """
    Use an ASCII DNS name and an absolute path such as /owner/project.git.
    Limit the path to 4096 bytes and each component to unreserved URI
    characters. Use an idle_ms value from 1 through 18,446,744,073,709.
    Use a nonzero port. Use the default TLS verification paths or supply
    a trusted PEM file of certificate authorities in roots. Give the file
    FileRead and FileStat. Keep it stable during construction. A symlink
    cannot serve as the PEM file.
    The 30 second connect timeout excludes DNS. idle_ms limits inactivity
    after connection. Neither timeout bounds the total transfer time.
    """
    _Endpoint(host, path, port)?
    _idle = MakeIdleTimeout(idle_ms) as IdleTimeout
    _connect = MakeConnectionTimeout(30_000) as ConnectionTimeout
    _auth = auth
    _ctx =
      recover val
        let ctx = SSLContext
        match \exhaustive\ roots
        | None => ctx.set_default_verify_paths()?
        | let pem: FilePath =>
          if not pem.caps(FileRead) or pem.path.contains("\x00") then error end
          let info = FileInfo(pem)?
          if not info.file or info.symlink then error end
          ctx.set_authority(pem)?
        end
        ctx
      end
    _host = host
    _path = path
    _port = port.string()
    _basic = credentials

  fun discover(done: {((git.Remote | Failure))} val) =>
    """
    List advertised upload refs.
    """
    _request(
      "git-upload-pack",
      None,
      {(result: (String | Failure)) =>
        match \exhaustive\ result
        | let body: String =>
          if body.at("# service=", 4) then
            done(git.Discover.upload(body))
          else
            done(git.InvalidData)
          end
        | let err: Failure => done(err)
        end
      } val)

  fun val discover_for_fetch(done: {((AdvertisedRefs | Failure))} val) =>
    """
    List refs once and let the caller select from that listing.
    Send the result to your actor before choosing a name.
    Give the result only to code that can fetch with these credentials.
    """
    discover(
      {(result: (git.Remote | Failure))(server = this) =>
        match \exhaustive\ result
        | let remote: git.Remote => done(AdvertisedRefs._create(server, remote))
        | let err: Failure => done(err)
        end
      } val)

  fun val fetch(
    name: String,
    done: {((git.Snapshot | Failure))} val,
    depth: U16 = 0)
  =>
    """
    Discover and fetch a ref. Depth zero requests all history.
    """
    fetch_pack(name, _snapshot(done), depth)

  fun val fetch_pack(
    name: String,
    done: {((git.PackedSnapshot | Failure))} val,
    depth: U16 = 1)
  =>
    """
    Fetch a ref and retain the pack for ReadPack. Unlike fetch, this
    method defaults to depth one. Use zero for all available history.
    """
    _fetch(
      {(remote: git.Remote): (git.Fetch | git.GitError) =>
        remote.fetch(name, depth)
      } val,
      done)

  fun val fetch_commit(
    hex: String,
    done: {((git.Snapshot | Failure))} val,
    depth: U16 = 1)
  =>
    """
    Fetch an exact commit by full lowercase ID. Default to depth one.
    Zero requests the full history. Discovery runs before validation.
    An invalid ID or missing capability prevents the upload request.
    """
    fetch_commit_pack(hex, _snapshot(done), depth)

  fun val fetch_commit_pack(
    hex: String,
    done: {((git.PackedSnapshot | Failure))} val,
    depth: U16 = 1)
  =>
    """
    Fetch an exact commit and retain the pack for ReadPack. This
    method defaults to depth one. Use zero for all available history.
    """
    _fetch(
      {(remote: git.Remote): (git.Fetch | git.GitError) =>
        remote.fetch_commit(hex, depth)
      } val,
      done)

  fun val fetch_commits(
    ids: Array[String] val,
    done: {((Array[git.Snapshot] val | Failure))} val,
    depth: U16 = 1)
  =>
    """
    Fetch 1 through 2,048 exact commits. The callback receives detached
    snapshots in input order, including repeats, or one failure.
    Each snapshot retains the shared object store.
    Use depth two for first-parent comparisons or zero for full history.
    After discovery, a bad count, invalid ID or missing capability
    prevents the upload request. Errors give no partial result.
    """
    discover(
      {(result: (git.Remote | Failure))(server = this, callback = done) =>
        match \exhaustive\ result
        | let remote: git.Remote =>
          match \exhaustive\ remote.fetch_commits(ids, depth)
          | let batch: git.FetchCommits =>
            server._request(
              "git-upload-pack",
              batch.body,
              {(reply: (String | Failure)) =>
                match \exhaustive\ reply
                | let body: String => callback(batch.finish(body))
                | let err: Failure => callback(err)
                end
              } val)
          | let err: git.GitError => callback(err)
          end
        | let err: Failure => callback(err)
        end
      } val)

  fun _snapshot(done: {((git.Snapshot | Failure))} val)
    : {((git.PackedSnapshot | Failure))} val
  =>
    {(result: (git.PackedSnapshot | Failure)) =>
      match \exhaustive\ result
      | let saved: git.PackedSnapshot => done(saved.snapshot)
      | let err: Failure => done(err)
      end
    } val

  fun val _fetch(
    select: {(git.Remote): (git.Fetch | git.GitError)} val,
    done: {((git.PackedSnapshot | Failure))} val)
  =>
    discover(
      {(result: (git.Remote | Failure))(server = this) =>
        match \exhaustive\ result
        | let remote: git.Remote =>
          match \exhaustive\ select(remote)
          | let fetch': git.Fetch => server._upload(fetch', done)
          | let err: git.GitError => done(err)
          end
        | let err: Failure => done(err)
        end
      } val)

  fun _upload(
    fetch': git.Fetch,
    done: {((git.PackedSnapshot | Failure))} val)
  =>
    _request(
      "git-upload-pack",
      fetch'.body,
      {(result: (String | Failure)) =>
        match \exhaustive\ result
        | let body: String => done(fetch'.finish_pack(body))
        | let err: Failure => done(err)
        end
      } val)

  fun val fetch_all(done: {((git.Repository | Failure))} val) =>
    """
    Fetch the advertised HEAD, branches and tags in one pack.
    Use fetch for a shallow snapshot or for refs in other namespaces.
    """
    _fetch_all(
      {(result: _AllResult) =>
        match \exhaustive\ result
        | (let all: git.FetchAll, let body: String) => done(all.finish(body))
        | let err: Failure => done(err)
        end
      } val)

  fun val fetch_bundle(done: {((git.Bundle | Failure))} val) =>
    """
    Fetch the same refs as fetch_all and retain the pack for offline use.
    Send the bundle to your actor to save its chunks in order. If the
    server advertises shallow boundaries and the upload succeeds, the
    callback receives Unsupported.
    """
    _fetch_all(
      {(result: _AllResult)(server = this) =>
        done(server._finish_bundle(result))
      } val)

  fun val refresh_bundle(
    saved: git.Repository,
    done: {((git.RefsUnchanged | git.Bundle | Failure))} val)
  =>
    """
    Check a trusted bundle from this repository with the same access
    rights. Pass the result of ReadBundle or a fetched bundle's repository.
    On RefsUnchanged, reuse the saved data. On a change, save the new
    bundle on your actor. To replace incomplete data, use fetch_bundle.

    If no HEAD, branch or tag remains, the callback receives MissingRef.
    Otherwise, if the server advertises shallow boundaries, the callback
    receives Unsupported. Both cases skip the POST.
    """
    discover(
      {(result: (git.Remote | Failure))(server = this, callback = done) =>
        match \exhaustive\ result
        | let remote: git.Remote =>
          match \exhaustive\ remote.refresh_bundle(saved)
          | let all: git.FetchAll =>
            server._upload_all(
              all,
              {(reply: _AllResult) =>
                callback(server._finish_bundle(reply))
              } val)
          | git.RefsUnchanged => callback(git.RefsUnchanged)
          | let err: git.GitError => callback(err)
          end
        | let err: Failure => callback(err)
        end
      } val)

  fun val refresh_private_bundle(
    saved: git.Bundle,
    done: {((git.RefsUnchanged | git.Bundle | Failure))} val)
  =>
    """
    Refresh a complete private cache from this trusted repository with
    the same access rights. The POST can disclose old commit IDs to the
    server. A replacement bundle retains deleted history. Keep it private.

    On RefsUnchanged keep the original. A change to the names alone can
    give a replacement without a POST. Use fetch_bundle for a fresh copy.

    If no HEAD, branch or tag remains, the callback receives MissingRef.
    Otherwise, if the server advertises shallow boundaries, the callback
    receives Unsupported. Both cases skip the POST.
    """
    discover(
      {(result: (git.Remote | Failure))(server = this, callback = done) =>
        match \exhaustive\ result
        | let remote: git.Remote =>
          match \exhaustive\ remote.refresh_private_bundle(saved)
          | let request: git.FetchBundleChanges =>
            server._request(
              "git-upload-pack",
              request.body,
              {(reply: (String | Failure)) =>
                match \exhaustive\ reply
                | let body: String => callback(request.finish(body))
                | let err: Failure => callback(err)
                end
              } val)
          | let other: (git.RefsUnchanged | git.Bundle | git.GitError) =>
            callback(other)
          end
        | let err: Failure => callback(err)
        end
      } val)

  fun _finish_bundle(result: _AllResult): (git.Bundle | Failure) =>
    match \exhaustive\ result
    | (let all: git.FetchAll, let body: String) => all.finish_bundle(body)
    | let err: Failure => err
    end

  fun val _fetch_all(done: {(_AllResult)} val) =>
    discover(
      {(result: (git.Remote | Failure))(server = this) =>
        match \exhaustive\ result
        | let remote: git.Remote =>
          match \exhaustive\ remote.fetch_all()
          | let all: git.FetchAll => server._upload_all(all, done)
          | git.MissingRef => done(git.MissingRef)
          end
        | let err: Failure => done(err)
        end
      } val)

  fun _upload_all(all: git.FetchAll, done: {(_AllResult)} val) =>
    _request(
      "git-upload-pack",
      all.body,
      {(result: (String | Failure)) =>
        match \exhaustive\ result
        | let body: String => done((all, body))
        | let err: Failure => done(err)
        end
      } val)

  fun val push(
    update: (git.Update | git.AtomicTags),
    done: {((None | Failure))} val)
  =>
    """
    Check an update from this same repository against fresh receive refs.
    Only done(None) confirms success. On UnknownOutcome read all affected
    refs in one discovery. Do not retry an ambiguous push automatically.
    """
    _request(
      "git-receive-pack",
      None,
      {(result: (String | Failure))(server = this) =>
        match \exhaustive\ result
        | let body: String =>
          if not body.at("# service=", 4) then
            done(git.InvalidData)
            return
          end
          match \exhaustive\ update.push(body)
          | let push': git.Push => server._receive(push', done)
          | let err: git.GitError => done(err)
          end
        | let err: Failure => done(err)
        end
      } val)

  fun _receive(push': git.Push, done: {((None | Failure))} val) =>
    _request(
      "git-receive-pack",
      push'.body,
      {(result: (String | Failure)) =>
        match \exhaustive\ result
        | let body: String => done(push'.finish(body))
        | let err: Failure => done(err)
        end
      } val)

  fun _request(
    service: String,
    body: (String | None),
    done: {((String | Failure))} val)
  =>
    let media: String = "application/x-" + service
    let post = body isnt None
    let expected: String =
      if post then media + "-result" else media + "-advertisement" end
    let auth = _basic
    let headers: http.Headers val =
      recover val
        let h = http.Headers
        h.set("accept", expected)
        h.set("connection", "close")
        h.set("cache-control", "no-cache")
        if post then h.set("content-type", media + "-request") end
        match auth
        | let b: Basic => h.set("authorization", b._header())
        end
        h
      end
    let request =
      match \exhaustive\ body
      | let data: String =>
        let target: String = _path + "/" + service
        http.HTTPRequest(http.POST, target, headers, data.array())
      | None =>
        http.HTTPRequest(
          http.GET,
          _path + "/info/refs?service=" + service,
          headers)
      end
    let write = post and (service == "git-receive-pack")
    let limit: USize = if post and not write then 75_497_472 else 8_388_608 end
    let config =
      http.ClientConnectionConfig(
        where max_body_size' = limit,
          idle_timeout' = _idle,
        connection_timeout' = _connect)
    _Exchange(_auth, _ctx, _host, _port, config, request, expected, write, done)

primitive _Endpoint
  fun apply(host: String, path: String, port: U16) ? =>
    if (host.size() == 0) or (host.size() > 253) or (port == 0) or
      (path.size() > 4096) or not path.at("/")
    then
      error
    end
    for part in host.split_by(".").values() do
      let n = part.size()
      if (n == 0) or (n > 63) or part.at("-") or (part(n - 1)? == '-') then
        error
      end
      for c in part.values() do
        if not _basic(c) then error end
      end
    end
    for part in path.trim(1).split_by("/").values() do
      if (part.size() == 0) or (part == ".") or (part == "..") then error end
      for c in part.values() do
        if not _basic(c) and (c != '_') and (c != '~') and (c != '.') then
          error
        end
      end
    end

  fun _basic(c: U8): Bool =>
    ((c >= 'a') and (c <= 'z')) or ((c >= 'A') and (c <= 'Z')) or
      ((c >= '0') and (c <= '9')) or (c == '-')
