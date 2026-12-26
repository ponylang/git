class val AtomicTags
  """
  Create one annotated tag and delete a different tag in one transaction.
  Use Snapshot.annotate_and_delete_tag to prepare the proposal.
  Use one trusted repository. The version tag must be absent and the
  trigger must still have its original ID. Neither name may be symbolic.

  All servers must honor atomic pushes from discovery through completion.
  Otherwise one change can succeed alone. The server must retain the
  original trigger object until the push completes. If it prunes that
  object after another writer moves the trigger, Git can delete the
  replacement and report success for both changes.
  """
  let created_name: String
  let created_id: ObjectId
  let deleted: TagRef
  embed _creation: Update

  new val _create(name: String, id: ObjectId, pack: String, trigger: TagRef) =>
    _creation = Update._create(name, None, id, pack)
    created_name = name
    created_id = id
    deleted = trigger

  fun push(advertisement: String): (Push | GitError) =>
    """
    Check the git-receive-pack advertisement. Require report-status,
    delete-refs and atomic. Return StaleRef if the server advertises
    the destination, omits the trigger or advertises a different
    trigger ID. Never split the push.
    """
    _creation._push(advertisement, deleted)
