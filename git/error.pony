type GitError is
  ( InvalidData
  | InvalidRequest
  | MissingObject
  | MissingRef
  | MissingPath
  | Conflict
  | ExportFailed
  | NoChanges
  | StaleRef
  | FetchRejected
  | Rejected
  | UnknownOutcome
  | Unsupported
  | ReadFailed )
  """
  Failures from reading Git data, preparing an update or checking a push.
  """

primitive InvalidData
  """
  The Git data is malformed or exceeds a decoding limit.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "The Git data is malformed or exceeds a decoding limit."

primitive InvalidRequest
  """
  The name, object ID, ID count, limit, metadata or file edit is invalid.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "The name, object ID, ID count, limit, metadata or file edit is invalid."

primitive MissingObject
  """
  A required Git object is missing.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "A required Git object is missing."

primitive MissingRef
  """
  The ref is missing from the available refs.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "The ref is missing from the available refs."

primitive MissingPath
  """
  The path does not exist in the selected tree.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "The path does not exist in the selected tree."

primitive NoChanges
  """
  The requested update leaves the tree or ref unchanged.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "The requested update leaves the tree or ref unchanged."

primitive StaleRef
  """
  The advertised ref differs from the expected value.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "The advertised ref differs from the expected value."

primitive Rejected
  """
  The server rejected the push.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "The server rejected the push."

primitive FetchRejected
  """
  The upload service returned an explicit error instead of a pack.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "The server rejected the fetch."

primitive UnknownOutcome
  """
  The push result is incomplete or invalid. Check the remote.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "The push result is incomplete or invalid. Check the remote."

primitive Unsupported
  """
  Unsupported capability, object type or format.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "Unsupported capability, object type or format."

primitive Conflict
  """
  The branch cannot fast-forward, or the branch or a path changed before replay.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "The branch cannot fast-forward or the edit conflicts with the branch."

primitive ExportFailed
  """
  The destination is invalid, lacks permissions or failed a filesystem
  operation during export.
  """
  fun string(): String =>
    """
    A diagnostic without server data.
    """
    "Cannot export the snapshot. Check for a partial directory."

primitive ReadFailed
  """
  A local file or directory could not be read.
  """
  fun string(): String =>
    """
    A diagnostic without the local path.
    """
    "Cannot read the Git directory."
