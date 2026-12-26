use "collections"

class val ObjectId is Equatable[ObjectId]
  """
  A Git SHA-1 object name. Compare IDs with ==.
  """
  let hex: String

  new val _create(raw: String) => hex = _Hex(raw)

  new val _from_hex(text: String) ? =>
    if text.size() != 40 then error end
    hex = text.lower()
    for c in hex.values() do _Hex.nibble(c)? end

  fun eq(that: ObjectId): Bool =>
    """
    True when both IDs name the same object.
    """
    hex == that.hex

  fun _raw(): String ? => _Hex.decode(hex)?

primitive _Suffix
  fun apply(text: String, suffix: String): Bool =>
    (text.size() >= suffix.size()) and
      text.at(suffix, (text.size() - suffix.size()).isize())

primitive _Names
  fun limit(): USize => 100_000

  fun max_length(): USize => 1024

  fun tag_name(name: String): Bool => name.at("refs/tags/") and valid(name)

  fun valid(name: String): Bool =>
    if (name.size() > max_length()) or not name.at("refs/") or
      _Suffix(name, ".") or name.contains("..") or name.contains("@{") or
      name.contains("//") or _Suffix(name, "/") or name.contains("/.") or
      name.contains(".lock/") or _Suffix(name, ".lock")
    then
      return false
    end
    for c in name.values() do
      if (c <= 32) or (c == 127) then return false end
      match c
      | '~' | '^' | ':' | '?' | '*' | '[' | '\\' => return false
      end
    end
    true

  fun zero(): String => "0000000000000000000000000000000000000000"

class _Packets
  embed _in: _Cursor

  new create(data: String) => _in = _Cursor(data)

  fun done(): Bool => _in.pos == _in.data.size()

  fun rest(): String => _in.data.trim(_in.pos)

  fun ref read(): (String | None) ? =>
    var n: USize = 0
    for c in _in.take(4)?.values() do
      n = (n << 4) or _Hex.nibble(c)?.usize()
    end
    if n == 0 then return None end
    if (n <= 4) or (n > 65520) then error end
    let body = _in.take(n - 4)?
    if _Suffix(body, "\n") then body.trim(0, body.size() - 1) else body end

  fun ref flush() ? =>
    if (read()? isnt None) or not done() then error end

primitive _Packet
  fun apply(body: String): String =>
    header(body.size()) + body

  fun header(bytes: USize): String =>
    let n = bytes + 4
    let out = recover iso String end
    for shift in [as USize: 12; 8; 4; 0].values() do
      out.push(_Hex.digit(((n >> shift) and 15).u8()))
    end
    consume out

primitive _Shallow
  fun apply(line: String) ? =>
    if (line.size() != 48) or not line.at("shallow ") then error end
    _Hex.decode(line.trim(8).lower())?

class val _Advertisement
  let refs: Map[String, ObjectId] val
  let caps: Set[String] val
  let shallow: Bool

  new val create(data: String, service: String) ? =>
    if data.size() > 8_388_608 then error end
    (refs, caps, shallow) = recover val _parse(data, service)? end

  fun tag _parse(data: String, service: String)
    : (Map[String, ObjectId], Set[String], Bool) ?
  =>
    let names = Map[String, ObjectId]
    let features = Set[String]
    let packets = _Packets(data)
    var line = packets.read()?
    if (line isnt None) and ((line as String) == ("# service=" + service)) then
      if packets.read()? isnt None then error end
      line = packets.read()?
    end
    var first = true
    var end_of_refs = false
    var has_shallow = false
    var previous: String = ""
    while line isnt None do
      let record = line as String
      if not first and record.at("shallow ") then
        _Shallow(record)?
        has_shallow = true
        end_of_refs = true
        line = packets.read()?
        continue
      end
      if end_of_refs then error end
      if (record.size() < 42) or (record(40)? != ' ') then error end
      let hex = record.trim(0, 40)
      var name = record.trim(41)
      if first and name.contains("\x00") then
        let split = name.find("\x00")?.usize()
        for cap in name.trim(split + 1).split_by(" ").values() do
          if cap.at("object-format=") and (cap != "object-format=sha1") then
            error
          end
          features.set(cap)
        end
        name = name.trim(0, split)
      end
      if hex == _Names.zero() then
        if not (first and (name == "capabilities^{}")) then error end
        first = false
        end_of_refs = true
        line = packets.read()?
        continue
      end
      let id = ObjectId._from_hex(hex)?
      if (service == "git-receive-pack") and (name == ".have") then
        previous = ""
      elseif (previous != "") and (name == (previous + "^{}")) then
        previous = ""
      else
        if names.contains(name) or (names.size() >= _Names.limit()) or
          ((name != "HEAD") and not _Names.valid(name))
        then
          error
        end
        names(name) = id
        previous = name
      end
      first = false
      line = packets.read()?
    end
    if not packets.done() then error end
    (names, features, has_shallow)

primitive Discover
  """
  Parse protocol v0 discovery bytes from info/refs or a stateless Git server.
  Pass only successful HTTP response bodies for the requested service.
  """
  fun upload(data: String): (Remote | InvalidData) =>
    """
    Parse a git-upload-pack advertisement for reading.
    """
    try Remote._create(_Advertisement(data, "git-upload-pack")?)
    else InvalidData
    end

class val Remote
  """
  Advertised refs and their exact, unpeeled IDs. Names include the refs/
  prefix except for HEAD. A peeled tag record is not a separate ref.
  """
  let refs: Map[String, ObjectId] val
  let _ad: _Advertisement

  new val _create(ad: _Advertisement) =>
    _ad = ad
    refs = ad.refs

  fun fetch(name: String, depth: U16 = 0): (Fetch | MissingRef | Unsupported) =>
    """
    Fetch one advertised ID. Zero requests all history. Positive depths
    count commits from the tip and require server support for shallow fetch.
    """
    let id = try refs(name)? else return MissingRef end
    if (depth > 0) and not _ad.caps.contains("shallow") then
      return Unsupported
    end
    Fetch._create(name, id, _ad.caps, depth)

  fun fetch_all(): (FetchAll | MissingRef) =>
    """
    Request the advertised HEAD, branches and tags in one pack.
    Omit other namespaces such as refs/pull/. Return MissingRef if none
    of the selected names appear in the advertisement.
    """
    let selected = recover iso Map[String, ObjectId] end
    for (name, id) in refs.pairs() do
      if (name == "HEAD") or name.at("refs/heads/") or name.at("refs/tags/")
      then
        selected(name) = id
      end
    end
    if selected.size() == 0 then return MissingRef end
    FetchAll._create(consume selected, _ad.caps, _ad.shallow)

  fun delete_tag(name: String): (Update | GitError) =>
    """
    Propose deletion of the advertised tag at its original object ID.
    Supply a full refs/tags/ name.
    """
    if not _Names.tag_name(name) then return InvalidRequest end
    try Update._create(name, refs(name)?, None, "") else MissingRef end

class val Fetch
  """
  Send body to git-upload-pack on the repository that advertised this ref.
  Use application/x-git-upload-pack-request and Git protocol v0.
  """
  let body: String
  let _name: String
  let _id: ObjectId
  let _shallow: Bool

  new val _create(
    name: String,
    id: ObjectId,
    caps: Set[String] val,
    depth: U16)
  =>
    _shallow = depth > 0
    _name = name
    _id = id
    body = _Upload.request([id].values(), caps, depth)

  fun finish(response: String): (Snapshot | GitError) =>
    """
    Read the upload result. Require a complete pack and peel tags to a commit.
    A missing object on a later path or history lookup fails that lookup.
    """
    try
      _Read.snapshot(_name, _id, _Upload.read(response, _shallow)?)
    else
      InvalidData
    end

class val FetchAll
  """
  Send body to git-upload-pack on the repository that advertised these refs.
  Use finish for a repository or finish_bundle to also get the bytes for
  offline use with ReadBundle.
  """
  let body: String
  let _refs: Map[String, ObjectId] val
  let _shallow: Bool

  new val _create(
    names: Map[String, ObjectId] val,
    caps: Set[String] val,
    shallow: Bool)
  =>
    _shallow = shallow
    _refs = names
    body = _Upload.request(names.values(), caps)

  fun finish(response: String): (Repository | GitError) =>
    """
    Require all requested tips in the pack. A tag can point to a blob or
    tree. Repository.snapshot checks for a commit when you open a ref.
    A missing object on a later path or history lookup fails that lookup.
    """
    try
      _Bundle.open(_refs, _Upload.pack(response)?)
    else
      InvalidData
    end

  fun finish_bundle(response: String): (Bundle | GitError) =>
    """
    Finish the fetch and retain the pack for offline use with ReadBundle.
    Check the pack and named tips. Later lookups can return MissingObject.
    Reject a server that advertises shallow boundaries with Unsupported.
    A server that supports shallow requests can still supply a full bundle.
    """
    if _shallow then return Unsupported end
    try
      let pack = _Upload.pack(response)?
      match \exhaustive\ _Bundle.open(_refs, pack)
      | let repo: Repository => Bundle._create(repo, pack)
      | let err: GitError => err
      end
    else
      InvalidData
    end

primitive _Upload
  fun request(
    ids: Iterator[ObjectId],
    caps: Set[String] val,
    depth: U16 = 0)
    : String
  =>
    let options = String
    for c in ["ofs-delta"; "no-progress"].values() do
      if caps.contains(c) then options.append(" " + c) end
    end
    if depth > 0 then options.append(" shallow") end
    let seen = Set[String]
    let out = recover iso String end
    let prefix: String = _Packet.header("want ".size() + 40 + 1) + "want "
    for id in ids do
      if seen.contains(id.hex) then continue end
      seen.set(id.hex)
      // Only the first want can carry capabilities.
      if seen.size() == 1 then
        out.append(_Packet("want " + id.hex + options + "\n"))
      else
        out .> append(prefix) .> append(id.hex) .> push('\n')
      end
    end
    if depth > 0 then out.append(_Packet("deepen " + depth.string() + "\n")) end
    out.append("00000009done\n")
    consume out

  fun read(response: String, shallow: Bool = false): _Objects ? =>
    let bytes = pack(response, shallow)?
    recover val _Pack.read(bytes)? end

  fun pack(response: String, shallow: Bool = false): String ? =>
    let packets = _Packets(response)
    if shallow then
      var left: USize = 100_000
      while true do
        match \exhaustive\ packets.read()?
        | None => break
        | let line: String =>
          left = left -? 1
          _Shallow(line)?
        end
      end
    end
    if (packets.read()? as String) != "NAK" then error end
    packets.rest()
