use "collections"

class _StagedTree
  let _items: Array[IndexEntry] val
  var _next: USize = 0
  var _trees: USize

  new create(items: Array[IndexEntry] val, trees: USize = 100_000) =>
    _items = items
    _trees = trees

  fun ref apply(): (ObjectId | InvalidData) =>
    try ObjectId._create(_tree("")?) else InvalidData end

  fun ref _tree(prefix: String): String ? =>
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
        body = _Tree.append(consume body, item.mode, name, item.id._raw()?)
        _next = _next + 1
      else
        // A conflicting file sorts before the directory. Other names
        // can separate them, for example a, a. and a/b.
        if files.contains(name) then error end
        // The slash sorts this entire subtree at its Git tree position.
        let sub = _tree(path.trim(0, slash + 1))?
        body = _Tree.append(consume body, "40000", name, sub)
      end
    end
    _Object(2, consume body)?.id
