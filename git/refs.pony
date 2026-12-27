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

  new val from_body(kind: ObjectKind, body: String) ? =>
    """
    Compute the Git SHA-1 ID of the raw body without a repository.
    Supply only the bytes after the Git object header. This constructor
    adds the header and applies no filters. The constructor fails if
    the combined size of the header and body exceeds USize.max_value().

    The ID does not establish that the object is well formed or that
    any repository contains it.
    """
    let code: U8 =
      match \exhaustive\ kind
      | CommitKind => 1
      | TreeKind => 2
      | BlobKind => 3
      | TagKind => 4
      end
    hex = _Hex(_Object(code, body)?.id)

  new val from_hex(text: String) ? =>
    """
    Parse exactly 40 lowercase hexadecimal digits. Reject the all-zero
    ID. This checks the spelling only. It does not look up the object.
    """
    _Names.check_id(text)?
    hex = text.clone()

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

  fun branch_name(name: String): Bool => name.at("refs/heads/") and valid(name)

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

  fun check_id(text: String) ? =>
    if (text.size() != 40) or (text == _Names.zero()) then error end
    for c in text.values() do _Hex.nibble(c)? end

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
  let _peeled: Array[ObjectId] val

  new val create(data: String, service: String) ? =>
    if data.size() > 8_388_608 then error end
    (refs, caps, shallow, _peeled) = recover val _parse(data, service)? end

  fun permits(id: ObjectId): Bool =>
    if caps.contains("allow-reachable-sha1-in-want") then return true end
    for tip in refs.values() do
      if tip == id then return true end
    end
    for target in _peeled.values() do
      if target == id then return true end
    end
    false

  fun permits_all(ids: Array[ObjectId] val): Bool =>
    if caps.contains("allow-reachable-sha1-in-want") then return true end
    // An advertisement can contain 100,000 refs. Avoid one scan per ID.
    let needed = Set[String]
    for id in ids.values() do needed.set(id.hex) end
    for tip in refs.values() do
      if needed.contains(tip.hex) then needed.unset(tip.hex) end
      if needed.size() == 0 then return true end
    end
    for target in _peeled.values() do
      if needed.contains(target.hex) then needed.unset(target.hex) end
      if needed.size() == 0 then return true end
    end
    false

  fun tag _parse(data: String, service: String)
    : (Map[String, ObjectId], Set[String], Bool, Array[ObjectId]) ?
  =>
    let names = Map[String, ObjectId]
    let features = Set[String]
    let peeled = Array[ObjectId]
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
        // A peeled target can be requested but is not a ref of its own.
        if (service == "git-upload-pack") and
          not features.contains("allow-reachable-sha1-in-want")
        then
          peeled.push(id)
        end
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
    (names, features, has_shallow, peeled)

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

primitive RefsUnchanged
  """
  The names and direct object IDs in the saved repository match the
  advertised HEAD, branches and tags. The comparison checks neither the
  symbolic target of HEAD nor the contents of the saved object store.
  """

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

  fun head_target(): (String | None | InvalidData) =>
    """
    Return the full ref name that the server advertises for symbolic
    HEAD. None means the server sent no mapping. This can happen even
    when HEAD names a branch. Invalid or conflicting HEAD mappings
    give InvalidData.

    Treat the name as untrusted metadata. The server can omit HEAD
    or the target from refs. Check the advertised IDs separately.
    """
    let prefix = "symref=HEAD:"
    var target: (String | None) = None
    for cap in _ad.caps.values() do
      if cap == "symref=HEAD" then return InvalidData end
      if cap.at(prefix) then
        let name = cap.trim(prefix.size())
        // The capability set already combines identical mappings.
        if (target isnt None) or not _Names.valid(name) then
          return InvalidData
        end
        target = name
      end
    end
    match target
    | let refname: String => refname.clone()
    end

  fun fetch(name: String, depth: U16 = 0): (Fetch | MissingRef | Unsupported) =>
    """
    Fetch one advertised ID. Zero requests all history. Positive depths
    count commits from the tip and require server support for shallow fetch.
    """
    let id = try refs(name)? else return MissingRef end
    // A key from refs can be a slice of the entire advertisement.
    _fetch(name.clone(), id, depth)

  fun fetch_commit(hex: String, depth: U16 = 1)
    : (Fetch | InvalidRequest | Unsupported)
  =>
    """
    Request an exact commit by its full lowercase nonzero SHA-1 ID.
    If the ID is absent from the advertised refs and peeled targets,
    the server must advertise allow-reachable-sha1-in-want.
    A positive depth requires shallow support. Zero requests the full
    history. The snapshot has no branch.
    """
    let id = try ObjectId.from_hex(hex)? else return InvalidRequest end
    _fetch(None, id, depth)

  fun fetch_commits(ids: Array[String] box, depth: U16 = 1)
    : (FetchCommits | InvalidRequest | Unsupported)
  =>
    """
    Request 1 through 2,048 exact commits in one pack. Supply full
    lowercase IDs as for fetch_commit. Repeated IDs count toward the
    limit but appear only once in the request. Return InvalidRequest
    for a bad count or ID before checking server capabilities.
    Depth zero requests all history. Positive depths require shallow
    support. Use depth two for first-parent comparisons.
    """
    if (ids.size() == 0) or (ids.size() > 2048) then return InvalidRequest end
    let pins: Array[ObjectId] val =
      try
        let checked = recover iso Array[ObjectId](ids.size()) end
        for hex in ids.values() do checked.push(ObjectId.from_hex(hex)?) end
        consume checked
      else
        return InvalidRequest
      end
    if (depth > 0) and not _ad.caps.contains("shallow") then
      return Unsupported
    end
    if not _ad.permits_all(pins) then return Unsupported end
    FetchCommits._create(pins, _ad.caps, depth)

  fun _fetch(name: (String | None), id: ObjectId, depth: U16)
    : (Fetch | Unsupported)
  =>
    if (depth > 0) and not _ad.caps.contains("shallow") then
      return Unsupported
    end
    if (name is None) and not _ad.permits(id) then return Unsupported end
    Fetch._create(name, id, _ad.caps, depth)

  fun fetch_all(): (FetchAll | MissingRef) =>
    """
    Request the advertised HEAD, branches and tags in one pack.
    Omit other namespaces such as refs/pull/. Return MissingRef if none
    of the selected names appear in the advertisement.
    """
    let selected = _selection()
    if selected.size() == 0 then return MissingRef end
    FetchAll._create(selected, _ad.caps, _ad.shallow)

  fun _selection(): Map[String, ObjectId] val =>
    let selected = recover iso Map[String, ObjectId] end
    for (name, id) in refs.pairs() do
      if _selected(name) then selected(name) = id end
    end
    consume selected

  fun refresh_bundle(saved: Repository)
    : (RefsUnchanged | FetchAll | MissingRef | Unsupported)
  =>
    """
    Compare the refs in a trusted bundle from this repository with the
    refs that fetch_all selects. Use the same access rights for both.
    On RefsUnchanged, keep the saved bundle. For a FetchAll result, send
    its body and call finish_bundle to get a replacement.
    Return MissingRef for an empty selection. Otherwise, return
    Unsupported if the server advertises shallow boundaries. To replace
    an incomplete bundle even when the refs match, use fetch_all directly.
    """
    match \exhaustive\ _compare(saved)
    | None => fetch_all()
    | let other: (RefsUnchanged | MissingRef | Unsupported) => other
    end

  fun refresh_private_bundle(saved: Bundle)
    : (RefsUnchanged | Bundle | FetchBundleChanges | MissingRef | Unsupported)
  =>
    """
    Refresh a complete private cache from the same trusted repository
    with the same access rights. This can send old commit IDs to the
    server. The new bundle retains deleted and rewritten history.

    Reuse saved on RefsUnchanged. A Bundle needs no upload. For
    FetchBundleChanges send body once and call finish on the response.
    Return MissingRef if no HEAD, branches or tags remain. Otherwise,
    return Unsupported if the server advertises shallow boundaries.
    """
    match \exhaustive\ _compare(saved.repository)
    | None =>
      let names = _selection()
      let known = Set[String]
      for (name, id) in saved.repository.refs.pairs() do
        if _selected(name) then known.set(id.hex) end
      end
      // An incidental object in a pack might lack its history.
      let wanted = recover iso Array[ObjectId] end
      for id in names.values() do
        if not known.contains(id.hex) then
          wanted.push(id)
          known.set(id.hex)
        end
      end
      if wanted.size() == 0 then
        return Bundle._create(names, saved._stored())
      end
      FetchBundleChanges._create(saved, names, consume wanted, _ad.caps)
    | let other: (RefsUnchanged | MissingRef | Unsupported) => other
    end

  fun _compare(saved: Repository)
    : (RefsUnchanged | None | MissingRef | Unsupported)
  =>
    var count: USize = 0
    for (name, id) in refs.pairs() do
      if not _selected(name) then continue end
      if _ad.shallow then return Unsupported end
      let old = try saved.refs(name)? else return None end
      if id != old then return None end
      count = count + 1
    end
    if count == 0 then return MissingRef end
    if count != saved.refs.size() then return None end
    RefsUnchanged

  fun _selected(name: String): Bool =>
    (name == "HEAD") or name.at("refs/heads/") or name.at("refs/tags/")

  fun tag_ref(name: String): (TagRef | InvalidRequest | MissingRef) =>
    """
    Keep the full name and direct ID of an advertised tag. Use this
    observation for conditional replacement or deletion. See
    Snapshot.replace_tag_with_commit and delete_tag for the requirements.
    """
    if not _Names.tag_name(name) then return InvalidRequest end
    try TagRef._create(name, refs(name)?) else MissingRef end

  fun delete_branch(name: String, expected: ObjectId): (Update | GitError) =>
    """
    Propose deletion of an ordinary branch at the expected direct ID.
    Supply a full refs/heads/ name. A missing branch gives MissingRef.
    A different ID gives StaleRef. This does not check for unmerged work
    or detect a branch that moved back to the same ID.

    Use a trusted server that protects important branches. Keep the branch
    nonsymbolic and the original object available through the push. Git
    can otherwise delete a different ref or a replacement branch.
    """
    if not _Names.branch_name(name) then return InvalidRequest end
    let observed = try refs(name)? else return MissingRef end
    if observed != expected then return StaleRef end
    Update._create(name.clone(), expected, None, "")

  fun delete_tag(name: String): (Update | GitError) =>
    """
    Propose deletion of the advertised tag at its original object ID.
    Supply a full refs/tags/ name on a trusted server. Use only ordinary
    tags. Git can follow a symbolic ref and delete its target.
    The server must retain the original object until the push completes.
    Otherwise Git can delete a replacement tag and report success.
    """
    match \exhaustive\ tag_ref(name)
    | let seen: TagRef => Update._create(name.clone(), seen.id, None, "")
    | let err: GitError => err
    end

class val PackedSnapshot
  """
  A snapshot with the original version 2 pack from the server.
  Keep snapshot.commit.hex with your trusted pins. Use ReadPack with
  that ID to reopen pack later. The reopened snapshot has no ref name.
  The pack can include other objects. Keep it private. Holding pack
  can keep the entire upload response in memory.
  """
  let snapshot: Snapshot
  let pack: String

  new val _create(view: Snapshot, bytes: String) =>
    snapshot = view
    pack = bytes

class val Fetch
  """
  Send body to git-upload-pack on the repository that supplied the refs.
  Use application/x-git-upload-pack-request and Git protocol v0.
  """
  let body: String
  let _name: (String | None)
  let _id: ObjectId
  let _shallow: Bool

  new val _create(
    name: (String | None),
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
    Read the upload result. For a named ref, peel tags to a commit. For
    fetch_commit, require the requested object itself to be a commit.
    Return FetchRejected for a standalone Git ERR packet with a message.
    A missing object on a later path or history lookup fails that lookup.
    """
    match \exhaustive\ finish_pack(response)
    | let result: PackedSnapshot => result.snapshot
    | let err: GitError => err
    end

  fun finish_pack(response: String): (PackedSnapshot | GitError) =>
    """
    Apply the same checks as finish and keep the pack for offline use.
    The pack omits the protocol headers. A later lookup can still fail
    if the server omitted a required object, such as a parent commit.
    """
    try
      match \exhaustive\ _Upload.pack(response, _shallow)?
      | FetchRejected => FetchRejected
      | let bytes: String =>
        let store: _Objects = recover val _Pack.read(bytes)? end
        let result =
          match \exhaustive\ _name
          | let name: String => _Read.snapshot(name, _id, store)
          | None => _Read.snapshot("", _id, store where peel = false)
          end
        match \exhaustive\ result
        | let view: Snapshot => PackedSnapshot._create(view, bytes)
        | let err: GitError => err
        end
      end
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
      match \exhaustive\ _Upload.pack(response)?
      | FetchRejected => FetchRejected
      | let pack: String => _Bundle.repository(_Bundle.open(_refs, pack))
      end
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
      let pack =
        match \exhaustive\ _Upload.pack(response)?
        | FetchRejected => return FetchRejected
        | let bytes: String => bytes
        end
      _Bundle.retain(_Bundle.open(_refs, pack))
    else
      InvalidData
    end

primitive _Upload
  fun request(
    ids: Iterator[ObjectId],
    caps: Set[String] val,
    depth: U16 = 0,
    haves: (Array[String] val | None) = None)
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
    out.append("0000")
    match haves
    | let ids': Array[String] val =>
      for id in ids'.values() do out.append(_Packet("have " + id + "\n")) end
    end
    out.append("0009done\n")
    consume out

  fun pack(response: String, shallow: Bool = false)
    : (String | FetchRejected) ?
  =>
    match \exhaustive\ reply(response, shallow)?
    | FetchRejected => FetchRejected
    | (let bytes: String, _) => bytes
    end

  fun reply(
    response: String,
    shallow: Bool,
    offered: (Array[String] val | None) = None)
    : ((String, Bool) | FetchRejected) ?
  =>
    let packets = _Packets(response)
    var line = packets.read()?
    match line
    | let first: String if first.at("ERR ") =>
      if (first.size() <= 4) or not packets.done() then error end
      return FetchRejected
    end
    if shallow then
      var left: USize = 100_000
      while line isnt None do
        left = left -? 1
        _Shallow(line as String)?
        line = packets.read()?
      end
      line = packets.read()?
    end
    let status = line as String
    if status == "NAK" then return (packets.rest(), false) end
    if (status.size() != 44) or not status.at("ACK ") then error end
    let ids = offered as Array[String] val
    if not ids.contains(status.trim(4), {(l, r) => l == r }) then error end
    (packets.rest(), true)
