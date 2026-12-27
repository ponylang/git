use "collections"

class val TaggedCommit
  """
  The nearest commit with a matching tag on a first-parent line.
  Distance counts first-parent links from the start. Zero means
  the start itself.
  The names array contains every matching tag ref for this commit in
  byte order. Treat these full ref names as untrusted bytes.
  """
  let commit: ObjectId
  let distance: USize
  let names: Array[String] val

  new val _create(id: ObjectId, steps: USize, aliases: Array[String] val) =>
    commit = id
    distance = steps
    names = aliases

primitive _NearTags
  fun _names(aliases: Array[String] box): Array[String] val =>
    let keys = recover iso Array[String](aliases.size()) end
    for name in aliases.values() do keys.push(name.clone()) end
    recover val Sort[Array[String], String](consume keys) end

  fun apply(
    store: (_Objects | _IndexedStore),
    refs: Map[String, ObjectId] val,
    start: ObjectId,
    peel: Bool,
    commits: USize = 100_000,
    links: USize = 500_000,
    tag_prefix: String box = "")
    : (TaggedCommit | None | GitError)
  =>
    let cache = Map[String, TagInfo]
    var id = start
    if peel then
      match \exhaustive\ _Read.peel_object(store, start, cache)
      | let obj: GitObject =>
        if obj.kind isnt CommitKind then return Unsupported end
        id = obj.id
      | let err: GitError => return err
      end
    end
    let index = Map[String, Array[String]]
    var remaining = links
    var distance: USize = 0
    while distance < commits do
      let info =
        match \exhaustive\ _Info(store, id, false)
        | let found: CommitInfo => found
        | let err: GitError => return err
        end
      if info.parents.size() > remaining then return InvalidData end
      remaining = remaining - info.parents.size()
      // Validate the start even if the repository has no tag refs.
      if distance == 0 then
        match \exhaustive\ _index(store, refs, cache, index, tag_prefix)
        | None => if index.size() == 0 then return None end
        | let err: GitError => return err
        end
      end
      try
        let aliases = index(id.hex)?
        return TaggedCommit._create(id, distance, _names(aliases))
      end
      try id = info.parents(0)? else return None end
      distance = distance + 1
    end
    InvalidData

  fun _index(
    store: (_Objects | _IndexedStore),
    refs: Map[String, ObjectId] val,
    cache: Map[String, TagInfo],
    index: Map[String, Array[String]],
    tag_prefix: String box)
    : (None | GitError)
  =>
    for (name, ref_id) in refs.pairs() do
      if not _Names.tag_name(name) then continue end
      if not name.at(tag_prefix, "refs/tags/".size().isize()) then continue end
      match \exhaustive\ _Read.peel_object(store, ref_id, cache)
      | let obj: GitObject =>
        if obj.kind is CommitKind then
          let aliases =
            try index(obj.id.hex)?
            else
              let group = Array[String]
              index(obj.id.hex) = group
              group
            end
          aliases.push(name)
        end
      | let err: GitError => return err
      end
    end
    None
