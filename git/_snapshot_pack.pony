use "collections"

primitive _SnapshotPack
  fun apply(
    snapshot: Snapshot box,
    entries: USize = _Tree.limit(),
    count: USize = _ObjectLimits.objects(),
    encoded: USize = _ObjectLimits.encoded())
    : (String | GitError)
  =>
    let objects = snapshot._store()
    let selected = Map[String, _Object]
    let commit =
      try objects(snapshot.commit._raw()?)? else return MissingObject end
    let root = try objects(snapshot._tree_id())? else return MissingObject end
    selected(commit.id) = commit
    selected(root.id) = root
    match \exhaustive\ _Read.trees(objects, selected, root, entries)
    | let err: GitError => return err
    | None => None
    end
    let items = Array[GitObject](selected.size())
    try
      for obj in selected.values() do
        items.push(GitObject._create(ObjectId._create(obj.id), obj)?)
      end
    else
      return InvalidData
    end
    match \exhaustive\ WritePack._write(items, count where encoded = encoded)
    | let bytes: String => bytes
    | InvalidRequest | InvalidData => InvalidData
    end
