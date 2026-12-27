type ObjectKind is (CommitKind | TreeKind | BlobKind | TagKind)
  """
  The kind of a Git object.
  """

class val GitObject
  """
  One object with its actual kind and uncompressed body. The body
  excludes the type and size header used to compute the ID. Treat it
  as untrusted bytes. A successful read does not validate the format
  of the body or follow any links in it.
  """
  let id: ObjectId
  let kind: ObjectKind
  let body: String

  new val _create(object_id: ObjectId, item: _Object) ? =>
    id = object_id
    body = item.body
    kind = _ObjectKind(item.kind)?

  new val from_body(kind': ObjectKind, body': String) ? =>
    """
    Supply the raw body without a header. The constructor computes
    the Git object ID. Fail if the header and body together exceed
    USize.max_value(). Use parse to inspect the body separately.
    """
    id = ObjectId.from_body(kind', body')?
    kind = kind'
    body = body'

  new val from_loose(bytes: String) ? =>
    """
    Decode one zlib stream and check the Git header and body size.
    Reject trailing bytes. Accept up to 64 MiB of input, 200,000
    DEFLATE blocks and 128 MiB after inflation, including the header.
    Compare id with the expected ID before using the object.
    """
    let item = _Loose(bytes, _Budget)?
    id = ObjectId._create(item.id)
    kind = _ObjectKind(item.kind)?
    body = item.body

  fun loose_bytes(): (String | InvalidData) =>
    """
    Encode the object for storage as a loose object. The compressed
    bytes can differ from another encoding of the same object.
    Return InvalidData if the header and body exceed 128 MiB together
    or the compressed output exceeds 64 MiB.
    """
    _loose_bytes(_ObjectLimits.decoded(), _ObjectLimits.encoded())

  fun _loose_bytes(decoded: USize, encoded: USize): (String | InvalidData) =>
    try
      let header = _ObjectHeader(_KindCode(kind), body.size())?
      if body.size() > (decoded -? header.size()) then error end
      recover val
        let out = String
        _Deflate.append(out, header + body, encoded)?
        out
      end
    else
      InvalidData
    end

  fun parse()
    : (CommitInfo | TagInfo | Array[Entry] val | String | InvalidData)
  =>
    """
    Inspect this body without looking up any other object. Return commit
    or tag metadata, immediate tree entries or the original blob bytes.
    The result can retain the entire body.

    Apply the same format checks as the commit, tag and tree readers.
    Reject unsupported tree names and trees with over 100,000 entries.
    Tree entries can contain the all-zero ID, which ObjectId.from_hex
    rejects. Return InvalidData on a parse failure. Treat all fields as
    untrusted. This method checks neither signatures nor linked objects.
    """
    try
      match \exhaustive\ kind
      | CommitKind => CommitInfo._parse(id, body)?
      | TagKind => TagInfo._parse(id, body)?
      | TreeKind => _Tree.parse(body, _Tree.limit())?
      | BlobKind => body
      end
    else
      InvalidData
    end

primitive _KindCode
  fun apply(kind: ObjectKind): U8 =>
    match \exhaustive\ kind
    | CommitKind => 1
    | TreeKind => 2
    | BlobKind => 3
    | TagKind => 4
    end

primitive _ObjectKind
  fun apply(code: U8): ObjectKind ? =>
    match code
    | 1 => CommitKind
    | 2 => TreeKind
    | 3 => BlobKind
    | 4 => TagKind
    else error
    end
