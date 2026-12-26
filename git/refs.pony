use "collections"

class val ObjectId is Equatable[ObjectId]
  """
  A Git SHA-1 object name. Compare IDs with ==.
  """
  let hex: String

  new val _create(raw: String) => hex = _Hex(raw)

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

  fun tag_name(name: String): Bool => name.at("refs/tags/") and valid(name)

  fun valid(name: String): Bool =>
    if (name.size() > 1024) or not name.at("refs/") or _Suffix(name, ".") or
      name.contains("..") or name.contains("@{")
    then
      return false
    end
    for c in name.values() do
      if (c <= 32) or (c == 127) then return false end
      match c
      | '~' | '^' | ':' | '?' | '*' | '[' | '\\' => return false
      end
    end
    for part in name.split_by("/").values() do
      if (part.size() == 0) or part.at(".") or _Suffix(part, ".lock") then
        return false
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
    let n = body.size() + 4
    let out = recover iso String end
    for shift in [as USize: 12; 8; 4; 0].values() do
      out.push(_Hex.digit(((n >> shift) and 15).u8()))
    end
    out.append(body)
    consume out

primitive _Shallow
  fun apply(line: String) ? =>
    if (line.size() != 48) or not line.at("shallow ") then error end
    _Hex.decode(line.trim(8).lower())?

class val _Advertisement
  let refs: Map[String, ObjectId] val
  let caps: Set[String] val

  new val create(data: String, service: String) ? =>
    if data.size() > 8_388_608 then error end
    (refs, caps) = recover val _parse(data, service)? end

  fun tag _parse(data: String, service: String)
    : (Map[String, ObjectId], Set[String]) ?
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
    var boundaries = false
    var previous: String = ""
    while line isnt None do
      let record = line as String
      if not first and record.at("shallow ") then
        _Shallow(record)?
        boundaries = true
        line = packets.read()?
        continue
      end
      if boundaries then error end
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
        boundaries = true
        line = packets.read()?
        continue
      end
      let id = ObjectId._create(_Hex.decode(hex.lower())?)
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
    (names, features)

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
    let options = String
    for c in ["ofs-delta"; "no-progress"].values() do
      if caps.contains(c) then options.append(" " + c) end
    end
    let deepen: String =
      if _shallow then
        options.append(" shallow")
        _Packet("deepen " + depth.string() + "\n")
      else
        ""
      end
    body =
      _Packet("want " + id.hex + options + "\n") + deepen +
      "00000009done\n"

  fun finish(response: String): (Snapshot | GitError) =>
    """
    Read the upload result. Require a complete pack and peel tags to a commit.
    A missing object on a later path or history lookup fails that lookup.
    """
    try
      let packets = _Packets(response)
      if _shallow then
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
      if (packets.read()? as String) != "NAK" then return InvalidData end
      let pack = packets.rest()
      let objects: _Objects = recover val _Pack.read(pack)? end
      _Read.snapshot(_name, _id, objects)
    else
      InvalidData
    end
