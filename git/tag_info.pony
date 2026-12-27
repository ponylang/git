primitive CommitKind
  """
  The tag declares a commit target.
  """

primitive TreeKind
  """
  The tag declares a tree target.
  """

primitive BlobKind
  """
  The tag declares a blob target.
  """

primitive TagKind
  """
  The tag declares another annotated tag as its target.
  """

type TagTargetKind is (CommitKind | TreeKind | BlobKind | TagKind)
  """
  The object type recorded in a tag's type header.
  """

class val TagInfo
  """
  One annotated tag. The target ID and kind come from the tag object.
  The reader does not follow the target or verify its kind. The internal
  name can differ from the ref name. A tag can omit the tagger header.

  Treat the name, tagger and message as untrusted bytes. The message
  includes everything after the blank line, including any signature.
  The reader does not convert encodings or verify signatures.
  """
  let id: ObjectId
  let target: ObjectId
  let target_kind: TagTargetKind
  let name: String
  let tagger: (String | None)
  let message: String

  new val _parse(tag_id: ObjectId, data: String) ? =>
    id = tag_id
    let input = _Cursor(data)
    target = ObjectId.from_hex(_Info.field(input, "object ")?)?
    target_kind =
      match _Info.field(input, "type ")?
      | "commit" => CommitKind
      | "tree" => TreeKind
      | "blob" => BlobKind
      | "tag" => TagKind
      else error
      end
    name = _Info.field(input, "tag ")?
    tagger =
      if data.at("tagger ", input.pos.isize()) then
        _Info.field(input, "tagger ")?
      end
    if (input.byte()? != '\n') or data.trim(0, input.pos).contains("\x00") then
      error
    end
    message = data.trim(input.pos)

  fun tagger_time(): (GitTime | InvalidData | None) =>
    """
    Read the tagger date using the rules of CommitInfo.author_time.
    Return None if there is no tagger header.
    """
    match \exhaustive\ tagger
    | let value: String => try GitTime._parse(value)? else InvalidData end
    | None => None
    end

primitive _TagInfo
  fun apply(objects: (_Objects | _IndexedStore), id: ObjectId)
    : (TagInfo | None | GitError)
  =>
    try
      match \exhaustive\ _Read._get(objects, id._raw()?)
      | let item: _Object =>
        if item.kind == 4 then TagInfo._parse(id, item.body)? end
      | let err: GitError => err
      end
    else
      InvalidData
    end
