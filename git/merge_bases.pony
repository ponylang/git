use "collections"

primitive MergeBases
  """
  Find all best common ancestors of two snapshots. A common ancestor
  is best when no other common ancestor descends from it.
  """
  fun apply(left: Snapshot, right: Snapshot)
    : (Array[ObjectId] val | GitError)
  =>
    """
    Return each best base once, in unspecified order. Unrelated histories
    give an empty array. Equal commit IDs give that commit alone.

    For different commit IDs each snapshot needs its complete history.
    A missing commit gives MissingObject even above a common ancestor.
    The walk checks commit kinds and tree and parent IDs. It does not
    follow tree links or inspect author and message fields. Each side
    allows 100,000 commits and 500,000 parent links. Exceeding a limit
    gives InvalidData.
    """
    match \exhaustive\ CompareHistory(left, right)
    | let result: HistoryComparison => result.bases
    | let err: GitError => err
    end

class _HistoryWalk
  let _left: (_Objects | _IndexedStore)
  let _right: (_Objects | _IndexedStore)
  let _commits: USize
  let _links: USize
  embed _ancestors: Set[String] = Set[String]
  embed _common: Array[String] = Array[String]
  embed _older: Set[String] = Set[String]
  var _failure: GitError = InvalidData

  new create(
    left: (_Objects | _IndexedStore),
    right: (_Objects | _IndexedStore),
    commits: USize = 100_000,
    links: USize = 500_000)
  =>
    _left = left
    _right = right
    _commits = commits
    _links = links

  fun ref apply(left: ObjectId, right: ObjectId)
    : (HistoryComparison | GitError)
  =>
    try
      if left == right then
        _commit(_left, left._raw()?)?
        return HistoryComparison._create(0, 0, recover val [left] end)
      end
      _walk(_left, left._raw()?, _ancestors, false)?
      let upstream = Set[String]
      _walk(_right, right._raw()?, upstream, true)?
      let bases = recover iso Array[ObjectId] end
      for id in _common.values() do
        if not _older.contains(id) then bases.push(ObjectId._create(id)) end
      end
      // Older common ancestors also contribute to the intersection.
      let shared = _common.size()
      HistoryComparison._create(
        _ancestors.size() - shared, upstream.size() - shared, consume bases)
    else
      _failure
    end

  fun ref range(base: (ObjectId | None), tip: ObjectId)
    : (Array[ObjectId] val | GitError)
  =>
    try
      match base
      | let start: ObjectId =>
        if start == tip then
          _commit(_left, start._raw()?)?
          return recover val Array[ObjectId] end
        end
        _walk(_left, start._raw()?, _ancestors, false)?
      end
      let seen = Set[String]
      let todo = Array[(String, Bool)] .> push((tip._raw()?, false))
      let result = recover iso Array[ObjectId] end
      var remaining = _links
      while todo.size() > 0 do
        (let id, let finished) = todo.pop()?
        if finished then
          result.push(ObjectId._create(id))
        elseif not (_ancestors.contains(id) or seen.contains(id)) then
          if seen.size() >= _commits then error end
          // Mark on entry. A parent already on the stack can also be
          // an ancestor of another parent we visit first.
          seen.set(id)
          let data = _commit(_right, id)?
          todo.push((id, true))
          var pos: USize = 46
          while data.at("parent ", pos.isize()) do
            remaining = remaining -? 1
            todo.push((_parent(data, pos)?, false))
            pos = pos + 48
          end
        end
      end
      // Each parent finishes before its children.
      result.reverse_in_place()
      consume result
    else
      _failure
    end

  fun _parent(data: String, pos: USize): String ? =>
    let id = _Read.header(data, "parent ", pos)?
    if data.at(_Names.zero(), (pos + 7).isize()) then error end
    id

  fun ref _commit(store: (_Objects | _IndexedStore), id: String): String ? =>
    match \exhaustive\ _Read._get(store, id)
    | let obj: _Object =>
      if (obj.kind != 1) or not obj.body.at("tree ") or
        (obj.body(45)? != '\n')
      then
        error
      end
      _Names.check_id(obj.body.trim(5, 45))?
      obj.body
    | let err: GitError =>
      _failure = err
      error
    end

  fun ref _walk(
    store: (_Objects | _IndexedStore),
    tip: String,
    seen: Set[String],
    second: Bool)
    ?
  =>
    if _commits == 0 then error end
    let todo = Array[String] .> push(tip)
    seen.set(tip)
    var remaining = _links
    while todo.size() > 0 do
      let id = todo.pop()?
      let data = _commit(store, id)?
      let common = second and _ancestors.contains(id)
      if common then _common.push(id) end
      var pos: USize = 46
      while data.at("parent ", pos.isize()) do
        remaining = remaining -? 1
        let parent = _parent(data, pos)?
        pos = pos + 48
        // Every parent of a common commit is also common. Marking
        // direct parents at each such commit excludes all older bases.
        if common then _older.set(parent) end
        if not seen.contains(parent) then
          if seen.size() >= _commits then error end
          seen.set(parent)
          todo.push(parent)
        end
      end
    end
