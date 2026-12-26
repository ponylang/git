use "collections"

class val Bundle
  """
  The fetched refs and objects with their Git version 2 bundle bytes.
  A later file or history lookup can still return MissingObject.
  Save chunks in order. The first chunk holds the refs and the second
  holds a self-contained pack. A private refresh can retain deleted
  history. Keep repository for lookups after saving.
  """
  let repository: Repository
  let chunks: Array[ByteSeq] val
  let _pack: _StoredPack

  new val _create(names: Map[String, ObjectId] val, pack: _StoredPack) =>
    repository = Repository._create(names, pack.objects)
    _pack = pack
    let header = recover iso String end
    header.append(_Bundle.signature())
    for (name, id) in names.pairs() do
      header .> append(id.hex) .> push(' ') .> append(name) .> push('\n')
    end
    header.push('\n')
    chunks = recover val [as ByteSeq: consume header; pack.data] end

  fun _stored(): _StoredPack => _pack

primitive ReadBundle
  """
  Open a Git version 2 bundle without prerequisites. The pack checksum
  does not cover the refs. Use a trusted source for revision pins.
  """
  fun apply(data: String): (Repository | GitError) =>
    """
    Supply at most 8 MiB of header and 64 MiB of pack data. Require at
    least one named tip and all tips in the pack. Later lookups can still
    report missing objects. Version 3 and prerequisites return Unsupported.
    """
    _Bundle.repository(_read(data))

  fun retain(data: String): (Bundle | GitError) =>
    """
    Open the same format as apply and retain the pack for a private
    refresh. The header can list the refs in a different order.
    Use only trusted complete bundles from the same repository and
    access scope as the server you will contact.
    """
    _Bundle.retain(_read(data))

  fun _read(data: String): (_CheckedPack | GitError) =>
    if data.at("# v3 git bundle\n") then return Unsupported end
    let header = data.trim(0, 8_388_608)
    if not header.at(_Bundle.signature()) then return InvalidData end
    var pos = _Bundle.signature().size()
    let names = recover iso Map[String, ObjectId] end
    try
      while header(pos)? != '\n' do
        if names.size() >= _Names.limit() then return InvalidData end
        let stop = header.find("\n", pos.isize())?.usize()
        let len = stop - pos
        if header(pos)? == '-' then
          if (names.size() > 0) or (len < 41) or
            ((len > 41) and (header(pos + 41)? != ' '))
          then
            return InvalidData
          end
          let prior = header.trim(pos + 1, pos + 41)
          if prior == _Names.zero() then return InvalidData end
          ObjectId._from_hex(prior)?
          return Unsupported
        end
        if (len < 42) or (len > (41 + _Names.max_length())) or
          (header(pos + 40)? != ' ')
        then
          return InvalidData
        end
        // Copy the name so retaining the map cannot retain the whole pack.
        let name: String = header.substring((pos + 41).isize(), stop.isize())
        if ((name != "HEAD") and not _Names.valid(name)) or names.contains(name)
        then
          return InvalidData
        end
        let hex = header.trim(pos, pos + 40)
        if hex == _Names.zero() then return InvalidData end
        names(name) = ObjectId._from_hex(hex)?
        pos = stop + 1
      end
      if names.size() == 0 then return InvalidData end
      _Bundle.open(consume names, data.trim(pos + 1))
    else
      InvalidData
    end

type _CheckedPack is (Map[String, ObjectId] val, _StoredPack)

primitive _Bundle
  fun signature(): String => "# v2 git bundle\n"

  fun open(names: Map[String, ObjectId] val, pack: String)
    : (_CheckedPack | GitError)
  =>
    try
      let stored = _StoredPack.read(pack)?
      if not stored.has_tips(names)? then return MissingObject end
      (names, stored)
    else
      InvalidData
    end

  fun repository(result: (_CheckedPack | GitError)): (Repository | GitError) =>
    match \exhaustive\ result
    | (let names: Map[String, ObjectId] val, let pack: _StoredPack) =>
      Repository._create(names, pack.objects)
    | let err: GitError => err
    end

  fun retain(result: (_CheckedPack | GitError)): (Bundle | GitError) =>
    match \exhaustive\ result
    | (let names: Map[String, ObjectId] val, let pack: _StoredPack) =>
      Bundle._create(names, pack)
    | let err: GitError => err
    end
