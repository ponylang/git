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
