use "files"

class _Export
  let _store: (_Objects | _IndexedStore)
  var _left: USize
  embed _files: Array[(String, String, Bool)] = Array[(String, String, Bool)]
  embed _dirs: Array[String] = Array[String]
  var _paths: USize = 16_777_216
  var _remaining: USize

  new create(
    objects: (_Objects | _IndexedStore),
    budget: USize = 134_217_728,
    entries: USize = _Tree.limit())
  =>
    _remaining = entries
    _store = objects
    _left = budget

  fun ref collect_directory(root: String, path: String): (None | GitError) =>
    if (path == "") or (path.size() > _Path.max_bytes()) or
      path.contains("\\")
    then
      return InvalidRequest
    end
    match \exhaustive\ _Read.directory(_store, root, path, _Tree.limit())
    | let id: String => collect(id)
    | let err: GitError => err
    end

  fun ref collect(id: String, prefix: String = "", depth: USize = 0)
    : (None | GitError)
  =>
    let tree =
      match \exhaustive\ _Read._get(_store, id)
      | let obj: _Object => obj
      | let err: GitError => return err
      end
    try
      _left = _left -? tree.body.size()
      let listing = _Tree(tree, _remaining)?
      _remaining = _remaining - listing.size()
      for entry in listing.values() do
        if (depth >= _Path.max_depth()) or
          ((prefix.size() + entry.name.size()) > _Path.max_bytes()) or
          entry.name.contains("\\")
        then
          return Unsupported
        end
        _paths = _paths -? (prefix.size() + entry.name.size())
        let path: String = prefix + entry.name
        match entry.mode
        | "40000" =>
          _dirs.push(path)
          let result = collect(entry.id._raw()?, path + "/", depth + 1)
          if result isnt None then return result end
        | "100644" | "100755" =>
          match \exhaustive\ _Read.blob(_store, entry)
          | let data: String =>
            _left = _left -? data.size()
            _files.push((path, data, entry.mode == "100755"))
          | let err: GitError => return err
          end
        else return Unsupported
        end
      end
      None
    else
      InvalidData
    end

  fun ref tar_bytes(root: String, limit: USize = 268_435_456)
    : (String ref | GitError)
  =>
    match \exhaustive\ collect(root)
    | let err: GitError => return err
    | None => None
    end
    try
      match \exhaustive\ _Ustar(_dirs, _files, limit)?
      | let data: String ref => data
      | None => Unsupported
      end
    else
      InvalidData
    end

  fun write(destination: FilePath): (None | ExportFailed) =>
    if destination.path.contains("\x00") then return ExportFailed end
    let caps = destination.caps
    if not (caps(FileMkdir) and caps(FileStat)) then return ExportFailed end
    if ((_dirs.size() + _files.size()) > 0) and not caps(FileLookup) then
      return ExportFailed
    end
    if (_files.size() > 0) and not (caps(FileCreate) and caps(FileRead) and
      caps(FileWrite) and caps(FileChmod))
    then
      return ExportFailed
    end
    if not destination.mkdir(true) then return ExportFailed end
    try
      for dir in _dirs.values() do
        if not destination.join(dir)?.mkdir(true) then return ExportFailed end
      end
      for (path, data, executable) in _files.values() do
        let file = CreateFile(destination.join(path)?) as File
        let ok = file.write(data)
        let mode = FileMode
        mode.owner_exec = executable
        mode.group_exec = executable
        mode.any_exec = executable
        let changed = file.chmod(consume mode)
        file.dispose()
        if not ok or not changed or (file.errno() isnt FileOK) then
          return ExportFailed
        end
      end
      None
    else
      ExportFailed
    end
