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
  Identify unique exact moves in a tree or staged comparison.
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
          _pair(candidates, rows)?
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
    rows: Array[(TreeChange | ExactRename | None)])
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
      end
      i = stop
    end
    pairs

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
