class val TagRef
  """
  A full tag name and its direct object ID as observed by the caller.
  For an annotated tag, id identifies the tag object. This value does
  not establish the repository identity or detect symbolic refs.
  Use ordinary, nonsymbolic tag refs on a trusted server.
  """
  let name: String
  let id: ObjectId

  new val _create(tag_name: String, direct_id: ObjectId) =>
    name = tag_name
    id = direct_id
