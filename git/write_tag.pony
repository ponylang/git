primitive WriteTag
  """
  Build an annotated tag object without creating a ref.
  """

  fun apply(
    target: ObjectId,
    target_kind: TagTargetKind,
    ref_name: String,
    tagger: Signature,
    message: String)
    : (GitObject | InvalidRequest)
  =>
    """
    Supply the direct target ID and kind. This call does not look up
    the target or follow tags. Supply the full refs/tags/ name. The
    tag body omits that prefix. The writer keeps every message byte,
    including NUL, and accepts an empty message.

    Return InvalidRequest for a zero ID, an invalid tag ref, a ref
    longer than 1,024 bytes or a tag body over 64 MiB.
    """
    _write(target, target_kind, ref_name, tagger, message, _Commit.limit())

  fun _write(
    target: ObjectId,
    target_kind: TagTargetKind,
    ref_name: String,
    tagger: Signature,
    message: String,
    budget: USize)
    : (GitObject | InvalidRequest)
  =>
    if (target.hex == _Names.zero()) or not _Names.tag_name(ref_name) then
      return InvalidRequest
    end
    try
      let body = _body(target, target_kind, ref_name, tagger, message, budget)?
      GitObject.from_body(TagKind, body)?
    else
      InvalidRequest
    end

  fun _body(
    target: ObjectId,
    target_kind: TagTargetKind,
    ref_name: String,
    tagger: Signature,
    message: String,
    budget: USize)
    : String ?
  =>
    // Supply a validated full tag ref. The body stores its short name.
    let kind = _ObjectHeader.name(_KindCode(target_kind))?
    let header: String =
      "object " + target.hex + "\ntype " + kind + "\ntag " +
      ref_name.trim("refs/tags/".size()) + "\ntagger " + tagger._format() + "\n"
    if message.size() > (budget -? header.size()) then error end
    header + message
