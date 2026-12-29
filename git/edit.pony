use "collections"

type Edit is (Put | Remove)
  """
  A file change relative to the root of a snapshot.
  """

class val Put
  """
  Insert or replace a regular file. By default, edits keep the executable
  bit on existing files. New files and complete replacements default to
  mode 100644. Use with_executable to set or clear the bit explicitly.
  """
  let path: String
  let data: String
  let _executable: (Bool | None)

  new val create(path': String, data': String) =>
    """
    Supply a slash-separated path and the exact bytes to commit.
    """
    path = path'
    data = data'
    _executable = None

  new val with_executable(path': String, data': String, executable': Bool) =>
    """
    Supply the full file contents even for a mode-only change. Use true for
    mode 100755 and false for mode 100644. Only mark trusted files executable.
    """
    path = path'
    data = data'
    _executable = executable'

  fun _mode(previous: String): String =>
    match _executable
    | true => "100755"
    | false => "100644"
    else previous
    end

class val Remove
  """
  Remove an existing file or symbolic link without following links.
  """
  let path: String
  let _symlink: Bool

  new val create(path': String) =>
    """
    Supply the slash-separated path of a regular or executable file.
    """
    path = path'
    _symlink = false

  new val symlink(path': String) =>
    """
    Remove only a symbolic link at this path. Reject a regular file
    even if it replaces a link between attempts.
    """
    path = path'
    _symlink = true

  fun _is_symlink(): Bool => _symlink

class val Signature
  """
  Author and committer identity for a commit, or tagger for an annotated tag.
  """
  let _line: String

  new val create(name: String, email: String, seconds: U64) ? =>
    """
    Use seconds since the Unix epoch in UTC. Limit each field to 1024
    bytes. Reject empty fields, leading or trailing spaces, control
    bytes and angle brackets.
    """
    _line = _SignatureLine(name, email, seconds, 0)?

  new val with_offset_minutes(
    name: String,
    email: String,
    seconds: U64,
    offset_minutes: I16)
    ?
  =>
    """
    Use the same name, email and Unix seconds as in create. Supply
    signed minutes east of UTC from -1439 to 1439. The constructor
    writes -0330 for -210 minutes and +0000 for zero. The seconds stay
    unchanged.
    """
    _line = _SignatureLine(name, email, seconds, offset_minutes)?

  new val from_header(value: String) ? =>
    """
    Reuse the value of an author, committer or tagger header. Omit the
    header name, the space after it and the final LF. Use the same name
    and email rules as create and the date format of CommitInfo.author_time.
    Preserve all bytes, including a -0000 offset. This checks the syntax
    only. It does not verify the identity.
    """
    // Two 1024-byte fields, 20 digits and 10 bytes for separators and offset.
    if value.size() > 2078 then error end
    let open = value.find(" <")?.usize()
    let close = value.find(">")?.usize()
    if close <= (open + 2) then error end
    _SignatureLine.fields(value.trim(0, open), value.trim(open + 2, close))?
    GitTime._parse(value)?
    _line = value + "\n"

  fun _format(): String => _line

primitive _SignatureLine
  fun fields(name: String, email: String) ? =>
    for field in [name; email].values() do
      if (field.size() == 0) or (field.size() > 1024) or field.at(" ") or
        _Suffix(field, " ")
      then
        error
      end
      for c in field.values() do
        if (c < 32) or (c == 127) or (c == '<') or (c == '>') then error end
      end
    end

  fun apply(name: String, email: String, seconds: U64, offset: I16): String ? =>
    if (offset < -1439) or (offset > 1439) then error end
    fields(name, email)?
    let stamp = seconds.string()
    let magnitude = offset.abs()
    let hours = (magnitude / 60).u8()
    let minutes = (magnitude % 60).u8()
    recover val
      let out = String(name.size() + email.size() + stamp.size() + 11)
      out .> append(name) .> append(" <") .> append(email) .> append("> ")
      out .> append(stamp) .> push(' ')
      out.push(if offset < 0 then '-' else '+' end)
      out .> push('0' + (hours / 10)) .> push('0' + (hours % 10))
      out .> push('0' + (minutes / 10)) .> push('0' + (minutes % 10))
      out.push(10)
      out
    end

primitive CreateBranch
  """
  Prepare the first commit of a new branch, with no parents.
  """
  fun apply(
    name: String,
    files: Array[Put] box,
    author: Signature,
    message: String)
    : (Update | GitError)
  =>
    """
    Supply a full refs/heads/ name and the complete set of regular files.
    Use each path once. No file can be a parent directory of another file.
    An empty set creates an empty tree. Supply a nonempty message without
    NUL bytes and include any final newline. CreateBranch returns
    InvalidRequest for invalid input. On servers with report-status,
    Update.push returns StaleRef if the branch already appears in discovery.
    """
    if not _Names.branch_name(name) then return InvalidRequest end
    let empty: _Objects = recover val Map[String, _Object] end
    _Commit(
      name, None, empty, "", files.values(), author, message
      where complete = true, old_id = None)

primitive _Commit
  fun limit(): USize => 67_108_864

  fun parent_limit(): USize => 100_000

  fun body(
    tree_hex: String,
    parents: Array[ObjectId] box,
    author: Signature,
    committer: Signature,
    message: String,
    budget: USize)
    : String ?
  =>
    let a = author._format()
    let c = committer._format()
    // The tree line, identity labels and blank line take 64 bytes.
    // Each formatted signature includes its newline.
    let size = 64 + (48 * parents.size()) + a.size() + c.size() + message.size()
    if size > budget then error end
    let out = recover iso String(size) end
    out .> append("tree ") .> append(tree_hex) .> push(10)
    for id in parents.values() do
      out .> append("parent ") .> append(id.hex) .> push(10)
    end
    out .> append("author ") .> append(a) .> append("committer ")
      .> append(c) .> push(10) .> append(message)
    consume out

  fun valid(message: String): Bool =>
    (message.size() > 0) and (message.size() <= _Commit.limit()) and
      not message.contains("\x00")

  fun apply(
    name: String,
    parent: (ObjectId | None),
    objects: _Objects,
    root: String,
    changes: Iterator[Edit],
    author: Signature,
    message: String,
    complete: Bool,
    old_id: (ObjectId | None))
    : (Update | GitError)
  =>
    if not valid(message) then return InvalidRequest end
    let reader: _TreeReader = _TreeReader
    try
      let batch: _Changes = _Changes
      for change in changes do batch.add(change, complete)? end
      if not complete and (batch.nodes.size() == 0) then return NoChanges end
      let builder = _Builder(objects, reader)
      let base = if complete then "" else root end
      let tree = builder.root_tree(base, batch)?
      if (parent isnt None) and (tree == root) then return NoChanges end
      let reuse_from =
        if complete and (batch.nodes.size() > 0) then root else "" end
      builder.build(name, parent, tree, message, author, reuse_from, old_id)?
    else
      reader.failure
    end

class _Changes
  embed nodes: Map[String, (Edit | _Changes)] = Map[String, (Edit | _Changes)]
  var _remaining: USize

  new create(limit: USize = _Commit.limit()) => _remaining = limit

  fun ref add(edit: Edit, complete: Bool = false) ? =>
    let path =
      match \exhaustive\ edit
      | let p: Put => p.path
      | let r: Remove => r.path
      end
    let parts = _Path.parts(path)?
    var dir = this
    for (i, part) in parts.pairs() do
      let leaf = (i + 1) == parts.size()
      let exists = dir.nodes.contains(part)
      if complete and not exists then
        if dir.nodes.size() >= _Tree.limit() then error end
        let mode = if leaf then (edit as Put)._mode("100644") else "40000" end
        _remaining = _remaining -? _Tree.entry_size(mode, part)?
        if leaf then _remaining = _remaining -? (edit as Put).data.size() end
      end
      if leaf then
        if exists then error end
        dir.nodes(part) = edit
      else
        if not exists then dir.nodes(part) = _Changes end
        dir = dir.nodes(part)? as _Changes
      end
    end

class _TreeReader
  var failure: GitError = InvalidRequest
  var _budget: USize = 134_217_728

  fun ref entries(store: _Objects, raw: String): Map[String, Entry] ? =>
    let items = Map[String, Entry]
    if raw != "" then
      failure = MissingObject
      let tree = store(raw)?
      failure = InvalidData
      _budget = _budget -? tree.body.size()
      for entry in _Tree(tree)?.values() do items(entry.name) = entry end
      failure = InvalidRequest
    end
    items

class _Builder
  let _reader: _TreeReader
  let _old: _Objects
  embed _previous: _ParentBlobs
  embed _seen: Set[String] = Set[String]
  embed _new: Array[_Object] = Array[_Object]
  var _budget: USize = _Commit.limit()

  new create(objects: _Objects, reader: _TreeReader) =>
    _old = objects
    _previous = _ParentBlobs(objects, "")
    _reader = reader

  fun ref _save(kind: U8, data: String): String ? =>
    _budget = _budget -? data.size()
    let obj = _Object(kind, data)?
    if not _seen.contains(obj.id) then
      _seen.set(obj.id)
      _new.push(obj)
    end
    obj.id

  fun ref root_tree(raw: String, changes: _Changes): String ? =>
    // A commit needs a root tree even when it contains no files.
    let id = _tree(raw, changes)?
    if id == "" then _save(2, "")? else id end

  fun _accepts(edit: Edit, mode: String): Bool =>
    match edit
    | let remove: Remove =>
      if remove._is_symlink() then return mode == "120000" end
    end
    (mode == "100644") or (mode == "100755")

  fun ref _tree(raw: String, changes: _Changes): String ? =>
    let entries = _reader.entries(_old, raw)?
    for (name, change) in changes.nodes.pairs() do
      let previous = try entries(name)? else None end
      match \exhaustive\ change
      | let sub: _Changes =>
        var before: String = ""
        if not (previous is None) then
          let e = previous as Entry
          if e.mode != "40000" then error end
          before = e.id._raw()?
        end
        let after = _tree(before, sub)?
        if after == "" then
          entries.remove(name)?
        else
          entries(name) = Entry._create(name, "40000", after)
        end
      | let edit: Edit =>
        var mode: String = "100644"
        if not (previous is None) then
          let file = previous as Entry
          mode = file.mode
          if not _accepts(edit, mode) then error end
          _previous.remember(file.id._raw()?)
        end
        match \exhaustive\ edit
        | let put: Put =>
          entries(name) =
            Entry._create(name, put._mode(mode), _save(3, put.data)?)
        | let remove: Remove => entries.remove(name)?
        end
      end
    end
    if entries.size() > _Tree.limit() then error end
    if entries.size() == 0 then return "" end
    _save(2, _Tree.encode(entries, _budget)?)?

  fun ref build(
    branch: String,
    parent: (ObjectId | None),
    root: String,
    message: String,
    author: Signature,
    reuse_from: String,
    old_id: (ObjectId | None))
    : Update ?
  =>
    let parents: Array[ObjectId] val =
      match \exhaustive\ parent
      | let id: ObjectId => [id]
      | None => []
      end
    let body =
      _Commit.body(_Hex(root), parents, author, author, message, _budget)?
    let next = ObjectId._create(_save(1, body)?)
    let list = recover iso Array[_Object] end
    _previous.scan(reuse_from)
    // The source of a move may follow its destination in the traversal.
    for obj in _new.values() do
      if (obj.kind != 3) or not _previous.contains(obj.id) then
        list.push(obj)
      end
    end
    Update._create(branch, old_id, next, _WritePack(consume list)?)

class _ParentBlobs
  // A local store can contain blobs absent from the server. Reuse only
  // blobs that files in the expected parent reference.
  let _store: _Objects
  embed _ids: Set[String] = Set[String]
  var _bytes: USize
  var _entries: USize

  new create(
    store: _Objects,
    root: String,
    bytes: USize = 8_388_608,
    entries: USize = _Tree.limit())
  =>
    _store = store
    _bytes = bytes
    _entries = entries
    scan(root)

  fun ref remember(raw: String) =>
    try
      if _store(raw)?.kind == 3 then _ids.set(raw) end
    end

  fun ref scan(root: String) =>
    // Reuse is optional. Keep proven matches if the old tree is
    // incomplete, malformed or too large to scan.
    if root != "" then try _visit(root, 0)? end end

  fun contains(id: String): Bool => _ids.contains(id)

  fun ref _visit(id: String, depth: USize) ? =>
    if depth >= _Path.max_depth() then error end
    let tree = _store(id)?
    _bytes = _bytes -? tree.body.size()
    let items = _Tree(tree, _entries)?
    _entries = _entries - items.size()
    for item in items.values() do
      match item.mode
      | "40000" => _visit(item.id._raw()?, depth + 1)?
      | "100644" | "100755" => remember(item.id._raw()?)
      end
    end
