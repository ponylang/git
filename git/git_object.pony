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
    kind =
      match item.kind
      | 1 => CommitKind
      | 2 => TreeKind
      | 3 => BlobKind
      | 4 => TagKind
      else error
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
