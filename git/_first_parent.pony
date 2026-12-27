primitive _HistoryLimits
  fun bytes(): USize => 134_217_728
  fun entries(): USize => 1_000_000
  fun links(): USize => 500_000

primitive _FirstParent
  fun peel_start(target: (String | ObjectId)): Bool =>
    match target
    | let name: String => true
    else false
    end

  fun valid(limit: USize): Bool => (limit > 0) and (limit <= 1_000)

  fun apply(
    store: (_Objects | _IndexedStore),
    start: ObjectId,
    peel: Bool,
    limit: USize)
    : (Array[CommitInfo] val | GitError)
  =>
    if not valid(limit) then return InvalidRequest end
    page(store, start, peel, limit)

  fun page(
    store: (_Objects | _IndexedStore),
    start: ObjectId,
    peel: Bool,
    limit: USize,
    links: USize = _HistoryLimits.links())
    : (Array[CommitInfo] val | GitError)
  =>
    let records = recover iso Array[CommitInfo] end
    var id = start
    var remaining = links
    while records.size() < limit do
      match \exhaustive\ _Info(store, id, peel and (records.size() == 0))
      | let info: CommitInfo =>
        if info.parents.size() > remaining then return InvalidData end
        remaining = remaining - info.parents.size()
        records.push(info)
        try id = info.parents(0)? else break end
      | let err: GitError => return err
      end
    end
    consume records
