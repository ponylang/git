use "collections"

primitive CommitTree
  """
  Create a commit object from a tree ID and an ordered list of parents.
  """

  fun apply(
    tree: ObjectId,
    parents: Array[ObjectId] box,
    author: Signature,
    message: String,
    committer: (Signature | None) = None)
    : (GitObject | InvalidRequest)
  =>
    """
    Supply no parents for a root. For a merge, supply the result tree.
    This call preserves parent order. It does not merge files or check
    that the objects exist or have the expected kinds. The committer
    defaults to the author. The message bytes stay intact.

    Return InvalidRequest for a zero ID, duplicate parents, more than
    100,000 parents, an empty message, a NUL in the message or a commit
    body over 64 MiB.
    """
    _write(tree, parents, author, message, committer, _Commit.limit())

  fun _write(
    tree: ObjectId,
    parents: Array[ObjectId] box,
    author: Signature,
    message: String,
    committer: (Signature | None),
    budget: USize)
    : (GitObject | InvalidRequest)
  =>
    if (tree.hex == _Names.zero()) or
      (parents.size() > _Commit.parent_limit()) or not _Commit.valid(message)
    then
      return InvalidRequest
    end
    try
      if parents.size() == 1 then
        if parents(0)?.hex == _Names.zero() then return InvalidRequest end
      elseif parents.size() > 1 then
        let seen = Set[String](parents.size())
        for id in parents.values() do
          if id.hex == _Names.zero() then return InvalidRequest end
          let before = seen.size()
          seen.set(id.hex)
          if seen.size() == before then return InvalidRequest end
        end
      end
      let who =
        match \exhaustive\ committer
        | let signature: Signature => signature
        | None => author
        end
      let body = _Commit.body(tree.hex, parents, author, who, message, budget)?
      GitObject.from_body(CommitKind, body)?
    else
      InvalidRequest
    end
