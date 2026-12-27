use "collections"

class val LineOrigins
  """
  First-parent origins for lines of one regular file at a pinned commit.
  """
  let tip: ObjectId
    """The commit whose file supplies the line numbers on every page."""
  let lines: Array[(ObjectId | None)] val
    """
    One entry per tip line in file order, starting at offset zero.
    An ID names the commit that introduced the line on this path.
    None means the walk has not found its origin yet.
    """
  let edges: USize
    """The number of first-parent steps on this page."""
  let next: (OriginCursor | None)
    """Pass this cursor to resume_line_origins while any lines are unknown."""

  new val _create(
    start: ObjectId,
    origins: Array[(ObjectId | None)] val,
    steps: USize,
    cursor: (OriginCursor | None) = None)
  =>
    tip = start
    lines = origins
    edges = steps
    next = cursor

class val OriginCursor
  """
  Resume a line origin search against the same object history.
  This cursor keeps positions and IDs without retaining file bodies.
  """
  let _parts: Array[String] val
  let _commit: ObjectId
  let _parent: ObjectId
  let _file: Entry
  let _state: _OriginState

  new val _create(
    parts: Array[String] val,
    commit: ObjectId,
    parent: ObjectId,
    file: Entry,
    state: _OriginState)
    ?
  =>
    _parts = parts
    _commit = commit
    _parent = parent
    // The original entry can retain the whole tree through its slices.
    _file = Entry._at_path(file, parts(parts.size() - 1)?)
    _state = state

  fun _resume(walk: _LineWalk, limit: USize): (LineOrigins | GitError) =>
    walk.advance(_parts, _commit, _parent, _file, _state, limit)

class val _OriginState
  let tip: ObjectId
  let lines: Array[(ObjectId | None)] val
  // Each pair holds a tip offset and its position in the current file.
  // Both columns increase, even after lines leave the search.
  let pending: Array[(USize, USize)] val

  new val create(start: ObjectId, count: USize) =>
    tip = start
    lines = recover val Array[(ObjectId | None)].init(None, count) end
    let positions = recover iso Array[(USize, USize)](count) end
    for i in Range[USize].till(0, count) do positions.push((i, i)) end
    pending = consume positions

  new val _step(
    start: ObjectId,
    origins: Array[(ObjectId | None)] val,
    positions: Array[(USize, USize)] val)
  =>
    tip = start
    lines = origins
    pending = positions

  fun finish(commit: ObjectId, edges: USize): LineOrigins ? =>
    if pending.size() == 0 then
      return LineOrigins._create(tip, lines, edges)
    end
    let found = lines.clone()
    for (offset, _) in pending.values() do found(offset)? = commit end
    LineOrigins._create(tip, consume found, edges)

  fun compare(child: ObjectId, edits: Array[LineChange] val): _OriginState ? =>
    let count = pending.size()
    let keep = recover iso Array[(USize, USize)](count) end
    let added = Array[USize]
    var i: USize = 0
    var old: USize = 0
    var fresh: USize = 0
    for (offset, line) in pending.values() do
      var inserted = false
      while i < edits.size() do
        let edit = edits(i)?
        if line < edit.after.offset then break end
        let stop = edit.after.offset + edit.after.count
        if line < stop then
          inserted = true
          break
        end
        old = edit.before.offset + edit.before.count
        fresh = stop
        i = i + 1
      end
      if inserted then
        added.push(offset)
      else
        // Unchanged gaps have equal lengths on both sides.
        keep.push((offset, old + (line - fresh)))
      end
    end
    if added.size() == 0 then
      return _OriginState._step(tip, lines, consume keep)
    end
    let found = lines.clone()
    for offset in added.values() do found(offset)? = child end
    _OriginState._step(tip, consume found, consume keep)

class _LineWalk
  let _store: (_Objects | _IndexedStore)
  embed _budget: _ListingBudget
  var _links: USize

  new create(
    store: (_Objects | _IndexedStore),
    bytes: USize = _HistoryLimits.bytes(),
    entries: USize = _HistoryLimits.entries(),
    links: USize = _HistoryLimits.links())
  =>
    _store = store
    _budget = _ListingBudget(bytes, entries)
    _links = links

  fun ref start(
    id: ObjectId,
    peel: Bool,
    parts: Array[String] val,
    limit: USize)
    : (LineOrigins | GitError)
  =>
    let info =
      match \exhaustive\ _info(id, peel)
      | let item: CommitInfo => item
      | let err: GitError => return err
      end
    let file =
      match \exhaustive\ _HistoryEntry(_store, info.tree, parts, _budget)
      | let entry: Entry => entry
      | None => return MissingPath
      | let err: GitError => return err
      end
    let body =
      match \exhaustive\ _Read.blob(_store, file)
      | let data: String => data
      | let err: GitError => return err
      end
    if body.size() > _LineLimits.bytes() then return InvalidData end
    try
      let count = _Lines(body, _LineLimits.lines())?.size()
      if (count == 0) or (info.parents.size() == 0) then
        let all = recover val Array[(ObjectId | None)].init(info.id, count) end
        return LineOrigins._create(info.id, all, 0)
      end
      let state = _OriginState(info.id, count)
      advance(parts, info.id, info.parents(0)?, file, state, limit)
    else
      InvalidData
    end

  fun ref _info(id: ObjectId, peel: Bool): (CommitInfo | GitError) =>
    match \exhaustive\ _Info(_store, id, peel)
    | let info: CommitInfo =>
      if info.parents.size() > _links then return InvalidData end
      _links = _links - info.parents.size()
      info
    | let err: GitError => err
    end

  fun ref advance(
    parts: Array[String] val,
    commit: ObjectId,
    parent: ObjectId,
    file: Entry,
    state: _OriginState,
    limit: USize)
    : (LineOrigins | GitError)
  =>
    var current = commit
    var next = parent
    var edges: USize = 0
    try
      while true do
        let info =
          match \exhaustive\ _info(next, false)
          | let item: CommitInfo => item
          | let err: GitError => return err
          end
        edges = edges + 1
        let older =
          match \exhaustive\ _HistoryEntry(_store, info.tree, parts, _budget)
          | let entry: Entry => entry
          | None => return state.finish(current, edges)?
          | let err: GitError => return err
          end
        if (older.mode != "100644") and (older.mode != "100755") then
          return state.finish(current, edges)?
        end
        let changed = older.id != file.id
        let remaining =
          if changed then
            match \exhaustive\ _compare(state, current, older, file)
            | let result: _OriginState => result
            | let err: GitError => return err
            end
          else
            state
          end
        if (remaining.pending.size() == 0) or (info.parents.size() == 0) then
          return remaining.finish(info.id, edges)?
        end
        current = info.id
        next = info.parents(0)?
        if changed or (edges == limit) then
          let cursor =
            OriginCursor._create(parts, current, next, older, remaining)?
          return LineOrigins._create(state.tip, remaining.lines, edges, cursor)
        end
      end
      InvalidData
    else
      InvalidData
    end

  fun ref _compare(
    state: _OriginState,
    child: ObjectId,
    older: Entry,
    file: Entry)
    : (_OriginState | GitError)
  =>
    let before =
      match \exhaustive\ _Read.blob(_store, older)
      | let data: String => data
      | let err: GitError => return err
      end
    let after =
      match \exhaustive\ _Read.blob(_store, file)
      | let data: String => data
      | let err: GitError => return err
      end
    match \exhaustive\ DiffLines(before, after)
    | let changes: Array[LineChange] val =>
      try state.compare(child, changes)? else InvalidData end
    | InvalidData => InvalidData
    end

primitive _OriginPath
  fun apply(path: String, limit: USize): Array[String] val ? =>
    if not _FirstParent.valid(limit) or (path.size() > _Path.max_bytes()) then
      error
    end
    // The cursor can outlive the caller's backing buffer.
    _Path.parts(path.clone())?
