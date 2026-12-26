use "collections"

class val Bundle
  """
  The fetched refs and objects with their Git version 2 bundle bytes.
  A later file or history lookup can still return MissingObject.
  Save chunks in order. The first chunk holds the refs and the second
  holds the original pack. Keep repository for lookups after saving.
  """
  let repository: Repository
  let chunks: Array[ByteSeq] val

  new val _create(repo: Repository, pack: String) =>
    repository = repo
    let header = recover iso String end
    header.append(_Bundle.signature())
    for (name, id) in repo.refs.pairs() do
      header .> append(id.hex) .> push(' ') .> append(name) .> push('\n')
    end
    header.push('\n')
    chunks = recover val [as ByteSeq: consume header; pack] end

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

primitive _Bundle
  fun signature(): String => "# v2 git bundle\n"

  fun open(names: Map[String, ObjectId] val, pack: String)
    : (Repository | GitError)
  =>
    try
      let store: _Objects = recover val _Pack.read(pack)? end
      for id in names.values() do
        if not store.contains(id._raw()?) then return MissingObject end
      end
      Repository._create(names, store)
    else
      InvalidData
    end
