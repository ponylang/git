use "collections"

class _StagedTree
  let _items: Array[IndexEntry] val
  var _next: USize = 0
  var _trees: USize

  new create(items: Array[IndexEntry] val, trees: USize = 100_000) =>
    _items = items
    _trees = trees

  fun ref apply(): (ObjectId | InvalidData) =>
    try ObjectId._create(_tree[None]("", None)?) else InvalidData end

  fun ref build(): (StagedTree | InvalidData) =>
    try
      let collector: _TreeCollector = _TreeCollector
      let id = _tree[_TreeCollector]("", collector)?
      collector.finish(id)?
    else
      InvalidData
    end

  fun ref _tree[A: (None | _TreeCollector)](prefix: String, collector: A)
    : String ?
  =>
    _trees = _trees -? 1
    let files = Set[String]
    var body = recover iso String end
    while _next < _items.size() do
      let item = _items(_next)?
      if item.intent_to_add then
        _next = _next + 1
        continue
      end
      let path = item.path
      if not path.at(prefix) then break end
      let slash =
        try path.find("/", prefix.size().isize())?.usize()
        else path.size()
        end
      let name = path.trim(prefix.size(), slash)
      if slash == path.size() then
        files.set(name)
        body = _Tree.append(consume body, item.mode, name, item.id)?
        _next = _next + 1
      else
        // A conflicting file sorts before the directory. Other names
        // can separate them, for example a, a. and a/b.
        if files.contains(name) then error end
        // The slash sorts this entire subtree at its Git tree position.
        let sub = _tree[A](path.trim(0, slash + 1), collector)?
        body = _Tree.append(consume body, "40000", name, sub)?
      end
    end
    let obj = _Object(2, consume body)?
    iftype A <: _TreeCollector then collector.add(obj)? end
    obj.id

class _TreeCollector
  embed _by_id: Map[String, GitObject] = Map[String, GitObject]
  var _objects: Array[GitObject] iso = recover iso Array[GitObject] end

  fun ref add(obj: _Object) ? =>
    match try _by_id(obj.id)? end
    | let prior: GitObject =>
      if prior.body != obj.body then error end
    else
      let item = GitObject._create(ObjectId._create(obj.id), obj)?
      _by_id(obj.id) = item
      _objects.push(item)
    end

  fun ref finish(id: String): StagedTree ? =>
    let root = _by_id(id)?
    let objects: Array[GitObject] val =
      _objects = recover iso Array[GitObject] end
    StagedTree._create(root, objects)
