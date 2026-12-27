use "collections"
use "files"

primitive _PackRange
  fun apply(file: File, offset: USize, length: USize): String ? =>
    file.seek_start(offset)
    if file.errno() isnt FileOK then error end
    let data: String = file.read_string(length)
    if (file.errno() isnt FileOK) or (data.size() != length) then error end
    data

class _IndexedPack
  """
  Cache only records read from this pack. A REF delta must find its
  base here even if another pack has already supplied that object.
  """
  let _file: File
  let _index: _PackIndex
  embed _cache: Map[USize, _Object] = Map[USize, _Object]

  new create(file: File, index: _PackIndex) =>
    _file = file
    _index = index

  fun matching_ids(found: _Matches) ? => _index.matching_ids(found)?

  fun ref dispose() => _file.dispose()

  fun ref find(id: String, budget: _Budget, crc: _Crc32 box)
    : (_Object | None | InvalidData | ReadFailed)
  =>
    try
      match \exhaustive\ _index.find(id)?
      | None => None
      | let pos: USize => _load(pos, budget, crc, 0)
      end
    else
      InvalidData
    end

  fun ref _load(pos: USize, budget: _Budget, crc: _Crc32 box, depth: USize)
    : (_Object | InvalidData | ReadFailed)
  =>
    // Check before following a base. A cycle has no first result from
    // which to measure the reconstructed depth.
    if depth > _Delta.max_depth() then return InvalidData end
    try
      if _cache.contains(pos) then return _cache(pos)? end
      (let size, let id, let check) = _index.record(pos)?
      budget.reserve(size, 1)?
      let data = try _PackRange(_file, pos, size)? else return ReadFailed end
      if crc(data)? != check then return InvalidData end
      let input = _Cursor(data)
      let entry = _PackEntry(input, pos, budget)?
      if input.pos != size then return InvalidData end
      let obj =
        match \exhaustive\ entry
        | let complete: _Object => complete
        | let delta: _Pending =>
          let offset =
            match \exhaustive\ delta.base
            | let raw: String => _index.find(raw)? as USize
            | let base: USize => base
            end
          match \exhaustive\ _load(offset, budget, crc, depth + 1)
          | let parent: _Object => _PackEntry.expand(parent, delta, budget)?
          | let err: (InvalidData | ReadFailed) => return err
          end
        end
      if obj.id != id then return InvalidData end
      _cache(pos) = obj
      obj
    else
      InvalidData
    end
