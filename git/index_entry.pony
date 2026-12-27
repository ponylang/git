class val IndexEntry
  """
  One entry in the staging index. The path contains raw bytes relative
  to the repository root. Mode uses the octal text from Entry. The ID
  can name an object that is absent from this repository.

  Stage 0 is a normal entry. During a conflict, stages 1, 2 and 3
  describe the base, our side and their side. Some stages can be absent.
  The flags record the index state. An intent-to-add entry reserves a
  path before the caller stages the file contents.
  """
  let path: String
  let mode: String
  let id: ObjectId
  let stage: U8
  let assume_valid: Bool
  let skip_worktree: Bool
  let intent_to_add: Bool

  new val _create(
    name: String,
    permissions: String,
    object_id: ObjectId,
    flags: USize,
    extended: USize)
  =>
    path = name
    mode = permissions
    id = object_id
    stage = ((flags >> 12) and 3).u8()
    assume_valid = (flags and 0x8000) != 0
    skip_worktree = (extended and 0x4000) != 0
    intent_to_add = (extended and 0x2000) != 0
