use "collections"

class val ExactRename
  """
  A possible move between two paths in the compared roots. Both
  records come from the original comparison.
  """
  let deletion: TreeChange
    """The change at the old path."""
  let addition: TreeChange
    """The change at the new path."""

  new val _create(old: TreeChange, fresh: TreeChange) =>
    deletion = old
    addition = fresh

primitive ExactRenames
  """
  Identify possible exact moves in a tree or staged comparison.
  """
  fun apply(changes: Array[TreeChange] box)
    : (Array[(TreeChange | ExactRename)] val | InvalidRequest)
  =>
    """
    Supply one complete comparison before filtering by path. Filtering
    can hide another possible match. This call cannot verify that all
    changes came from the same comparison or that the list is complete.

    Pair a deletion and an addition if they are the only candidates
    with that nonzero object ID and file type. Regular and executable
    files have the same type. Links and submodules have distinct types.
    This call does not read objects or identify edits or directory moves.

    Return each pair at the position of the addition. Omit the paired
    deletion and keep all other changes in order. Leave the input
    unchanged. Return InvalidRequest for paths outside strictly increasing
    byte order, more than 200,000 changes or more than 32 MiB of paths.
    """
    _match(changes, false)

  fun prefer_basename(changes: Array[TreeChange] box)
    : (Array[(TreeChange | ExactRename)] val | InvalidRequest)
  =>
    """
    Use the same input, limits and result order as apply. Also pair
    ambiguous additions and deletions with the same nonzero object ID
    and file type.

    Process additions in path byte order. For each addition, consider
    the first 100 unused matching deletions in path byte order. Take
    the first with the same final path component, compared byte for
    byte. If none has that name, take the first available deletion.
    An earlier addition can take a later addition's only name match.
    Reversing the comparison can give different pairs.
    """
    _match(changes, true)

  fun _match(changes: Array[TreeChange] box, prefer: Bool)
    : (Array[(TreeChange | ExactRename)] val | InvalidRequest)
  =>
    try
      let candidates = Array[_RenameCandidate]
      var adds: USize = 0
      if changes.size() > 200_000 then error end
      var remaining: USize = 33_554_432
      var previous = ""
      for (i, change) in changes.pairs() do
        if change.path <= previous then error end
        remaining = remaining -? change.path.size()
        previous = change.path
        let item =
          match (change.before, change.after)
          | (let old: Entry, None) => old
          | (None, let fresh: Entry) => fresh
          else
            continue
          end
        if item.id.hex == _Names.zero() then continue end
        if change.before is None then adds = adds + 1 end
        candidates.push(_RenameCandidate(i, item))
      end
      let rows = Array[(TreeChange | ExactRename | None)](changes.size())
      for change in changes.values() do rows.push(change) end
      let pairs =
        if (adds > 0) and (adds < candidates.size()) then
          _pair(candidates, rows, prefer)?
        else
          USize(0)
        end
      let size = changes.size() - pairs
      let result = recover iso Array[(TreeChange | ExactRename)](size) end
      for row in rows.values() do
        match \exhaustive\ row
        | None => None
        | let value: (TreeChange | ExactRename) => result.push(value)
        end
      end
      consume result
    else
      InvalidRequest
    end

  fun _pair(
    candidates: Array[_RenameCandidate],
    rows: Array[(TreeChange | ExactRename | None)],
    prefer: Bool)
    : USize ?
  =>
    var pairs: USize = 0
    Sort[Array[_RenameCandidate], _RenameCandidate](candidates)
    var i: USize = 0
    while i < candidates.size() do
      let first = candidates(i)?
      var stop = i + 1
      while (stop < candidates.size()) and (candidates(stop)? == first) do
        stop = stop + 1
      end
      if (stop - i) == 2 then
        let x = first.index
        let y = candidates(i + 1)?.index
        let a = rows(x)? as TreeChange
        let b = rows(y)? as TreeChange
        if (a.before is None) and (b.after is None) then
          rows(x)? = ExactRename._create(b, a)
          rows(y)? = None
          pairs = pairs + 1
        elseif (a.after is None) and (b.before is None) then
          rows(y)? = ExactRename._create(a, b)
          rows(x)? = None
          pairs = pairs + 1
        end
      elseif prefer and ((stop - i) > 2) then
        pairs = pairs + _choose(candidates, i, stop, rows)?
      end
      i = stop
    end
    pairs

  fun _choose(
    candidates: Array[_RenameCandidate],
    start: USize,
    stop: USize,
    rows: Array[(TreeChange | ExactRename | None)])
    : USize ?
  =>
    let sources = Array[USize]
    let targets = Array[USize]
    for i in Range[USize].till(start, stop) do
      let index = candidates(i)?.index
      if (rows(index)? as TreeChange).after is None then
        sources.push(index)
      else
        targets.push(index)
      end
    end
    let count = sources.size().min(targets.size())
    if count == 0 then return 0 end

    // The group sort compares IDs and types. Restore path order on
    // both sides before choosing among equal candidates.
    Sort[Array[USize], USize](sources)
    Sort[Array[USize], USize](targets)
    let limit = sources.size().min(100)
    let window = Array[(USize, String)](limit)
    var next: USize = 0
    for i in Range[USize].till(0, count) do
      while (window.size() < limit) and (next < sources.size()) do
        let index = sources(next)?
        let path = (rows(index)? as TreeChange).path
        window.push((index, _Path.basename(path)))
        next = next + 1
      end
      let target = targets(i)?
      let fresh = rows(target)? as TreeChange
      let name = _Path.basename(fresh.path)
      var pick: USize = 0
      for (j, candidate) in window.pairs() do
        if candidate._2 == name then
          pick = j
          break
        end
      end
      let source = window.delete(pick)?._1
      rows(target)? = ExactRename._create(rows(source)? as TreeChange, fresh)
      rows(source)? = None
    end
    count

class val _RenameCandidate is Comparable[_RenameCandidate]
  let index: USize
  let _id: String
  let _family: String

  new val create(i: USize, item: Entry) =>
    index = i
    _id = item.id.hex
    _family = if item.mode == "100755" then "100644" else item.mode end

  fun eq(that: _RenameCandidate box): Bool =>
    (_id == that._id) and (_family == that._family)

  fun lt(that: _RenameCandidate box): Bool =>
    if _id == that._id then _family < that._family else _id < that._id end
