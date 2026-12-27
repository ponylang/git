use "collections"

type RenameChange is (TreeChange | ExactRename | EditedRename)
  """
  An unpaired change or a possible file move in a comparison.
  """

class val EditedRename
  """
  A possible move between regular files with different object IDs.
  Both records come from the original comparison.
  """
  let deletion: TreeChange
    """The change at the old path."""
  let addition: TreeChange
    """The change at the new path."""
  let score: SimilarityScore
    """The content score. Different objects can score 100%."""

  new val _create(old: TreeChange, fresh: TreeChange, value: SimilarityScore) =>
    deletion = old
    addition = fresh
    score = value

primitive _DetectRenames
  fun apply(
    changes: Array[TreeChange] box,
    reader: (_Objects | _Local),
    body_limit: USize = BlobSimilarity._limit(),
    total_limit: USize = 33_554_432,
    work_limit: USize = 67_108_864)
    : (Array[RenameChange] val | GitError)
  =>
    match \exhaustive\ ExactRenames.prefer_basename(changes)
    | InvalidRequest => InvalidRequest
    | let exact: Array[(TreeChange | ExactRename)] val =>
      let search = _RenameSearch(exact, body_limit, total_limit, work_limit)
      search(reader)
    end

class _RenameFile
  let index: USize
  let entry: Entry
  let name: String
  var body: String = ""
  var used: Bool = false

  new create(i: USize, change: TreeChange, item: Entry) =>
    index = i
    entry = item
    name = _Path.basename(change.path)

class _RenameSearch
  embed _rows: Array[(RenameChange | None)] = Array[(RenameChange | None)]
  embed _sources: Array[_RenameFile] = Array[_RenameFile]
  embed _targets: Array[_RenameFile] = Array[_RenameFile]
  embed _scores: Array[SimilarityScore] = Array[SimilarityScore]
  let _body_limit: USize
  let _total_limit: USize
  let _work_limit: USize

  new create(
    exact: Array[(TreeChange | ExactRename)] val,
    body_limit: USize,
    total_limit: USize,
    work_limit: USize)
  =>
    _body_limit = body_limit
    _total_limit = total_limit
    _work_limit = work_limit
    _rows.reserve(exact.size())
    for (i, row) in exact.pairs() do
      _rows.push(row)
      match row
      | let change: TreeChange =>
        match (change.before, change.after)
        | (let old: Entry, None) => _add(_sources, i, change, old)
        | (None, let fresh: Entry) => _add(_targets, i, change, fresh)
        end
      end
    end

  fun _pair_limit(): USize => 4096

  fun _add(
    files: Array[_RenameFile],
    i: USize,
    change: TreeChange,
    entry: Entry)
  =>
    // One excess candidate proves overflow unless the other side is empty.
    if files.size() > _pair_limit() then return end
    if ((entry.mode == "100644") or (entry.mode == "100755")) and
      (entry.id.hex != _Names.zero())
    then
      files.push(_RenameFile(i, change, entry))
    end

  fun ref apply(reader: (_Objects | _Local))
    : (Array[RenameChange] val | GitError)
  =>
    if (_sources.size() == 0) or (_targets.size() == 0) then
      return _result()
    end
    if _sources.size() > (_pair_limit() / _targets.size()) then
      return InvalidRequest
    end
    match \exhaustive\ reader
    | let objects: _Objects => detect(objects)
    | let local: _Local => local.detect_renames(this)
    end

  fun ref detect(objects: (_Objects | _IndexedStore))
    : (Array[RenameChange] val | GitError)
  =>
    match _load(objects)
    | let err: GitError => return err
    end
    try
      _score()?
      _select()?
      _result()
    else
      InvalidData
    end

  fun ref _load(objects: (_Objects | _IndexedStore)): (None | GitError) =>
    let cache = Map[String, String]
    var remaining = _total_limit
    for files in [_sources; _targets].values() do
      for file in files.values() do
        let id = file.entry.id.hex
        try
          file.body = cache(id)?
        else
          match \exhaustive\ _Read.blob(objects, file.entry)
          | let err: GitError => return err
          | let body: String =>
            if (body.size() > _body_limit) or (body.size() > remaining) then
              return InvalidData
            end
            remaining = remaining - body.size()
            cache(id) = body
            file.body = body
          end
        end
      end
    end
    None

  fun ref _score() ? =>
    var remaining = _work_limit
    var workspace: (_SpanCounts | None) = None
    let zero = SimilarityScore._create(0)
    for target in _targets.values() do
      let a = target.body.size()
      for source in _sources.values() do
        let b = source.body.size()
        if (a.min(b) * 2) < a.max(b) then
          // Even complete overlap cannot reach half the larger size.
          _scores.push(zero)
          continue
        end
        remaining = remaining -? (a + b)
        if workspace is None then workspace = _SpanCounts.reusable() end
        let score = BlobSimilarity._score(source.body, target.body, workspace)
        _scores.push(score as SimilarityScore)
      end
    end

  fun _names(files: Array[_RenameFile] box): Map[String, USize] =>
    let counts = Map[String, USize]
    for file in files.values() do
      counts(file.name) = counts.get_or_else(file.name, 0) + 1
    end
    counts

  fun ref _select() ? =>
    let old = _names(_sources)
    let fresh = _names(_targets)
    // Strong unique names take precedence over higher scores elsewhere.
    for (i, target) in _targets.pairs() do
      if (fresh(target.name)? != 1) or
        (old.get_or_else(target.name, 0) != 1)
      then
        continue
      end
      for (j, source) in _sources.pairs() do
        if source.name == target.name then
          let score = _scores((i * _sources.size()) + j)?
          if score.points >= 45_000 then _pair(source, target, score)? end
          break
        end
      end
    end
    let choices = Array[_RenameChoice]
    for (i, target) in _targets.pairs() do
      if not target.used then _rank(i, target, choices)? end
    end
    Sort[Array[_RenameChoice], _RenameChoice](choices)
    for choice in choices.values() do
      let source = _sources(choice.source)?
      let target = _targets(choice.target)?
      if not (source.used or target.used) then
        _pair(source, target, choice.score)?
      end
    end

  fun ref _rank(i: USize, target: _RenameFile, choices: Array[_RenameChoice])
    ?
  =>
    // Even a zero score can affect the order of later ties.
    let slots = Array[_RenameChoice](4)
    for (j, source) in _sources.pairs() do
      if source.used then continue end
      let score = _scores((i * _sources.size()) + j)?
      let same = source.name == target.name
      if slots.size() < 4 then
        slots.push(_RenameChoice(j, i, score, same, slots.size()))
      else
        var worst: USize = 0
        for k in Range[USize].till(1, 4) do
          if slots(k)?.loses_to(slots(worst)?.score, slots(worst)?.same) then
            worst = k
          end
        end
        if slots(worst)?.loses_to(score, same) then
          slots(worst)? = _RenameChoice(j, i, score, same, worst)
        end
      end
    end
    for choice in slots.values() do
      if choice.score.points >= 30_000 then choices.push(choice) end
    end

  fun ref _pair(
    source: _RenameFile,
    target: _RenameFile,
    score: SimilarityScore)
    ?
  =>
    let old = _rows(source.index)? as TreeChange
    let fresh = _rows(target.index)? as TreeChange
    _rows(source.index)? = None
    _rows(target.index)? = EditedRename._create(old, fresh, score)
    source.used = true
    target.used = true

  fun _result(): Array[RenameChange] val =>
    let size = _rows.size()
    let rows = recover iso Array[RenameChange](size) end
    for row in _rows.values() do
      match row
      | let value: RenameChange => rows.push(value)
      end
    end
    consume rows

class val _RenameChoice is Comparable[_RenameChoice]
  let source: USize
  let target: USize
  let score: SimilarityScore
  let same: Bool
  let slot: USize

  new val create(
    s: USize,
    t: USize,
    value: SimilarityScore,
    name: Bool,
    k: USize)
  =>
    source = s
    target = t
    score = value
    same = name
    slot = k

  fun loses_to(other: SimilarityScore, name: Bool): Bool =>
    if score.points == other.points then name and not same
    else score.points < other.points
    end

  fun eq(that: _RenameChoice box): Bool =>
    (score.points == that.score.points) and (same == that.same) and
      (target == that.target) and (slot == that.slot)

  fun lt(that: _RenameChoice box): Bool =>
    if (score.points != that.score.points) or (same != that.same) then
      that.loses_to(score, same)
    elseif target != that.target then
      target < that.target
    else
      slot < that.slot
    end
