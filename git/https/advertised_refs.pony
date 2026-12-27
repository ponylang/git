use "collections"
use git = ".."

class val AdvertisedRefs
  """
  The refs from a single Server.discover_for_fetch call. Each name
  maps to the direct ID, including the tag object for an annotated tag.

  This value retains the server and its credentials. Holders can fetch
  repeatedly from that repository. Share only refs with code that can
  inspect the listing but must have no network access. A key can retain
  the advertisement bytes. Keep the returned snapshot's name instead.
  """
  let refs: Map[String, git.ObjectId] val
  let _server: Server
  let _remote: git.Remote

  new val _create(server: Server, remote: git.Remote) =>
    _server = server
    _remote = remote
    refs = remote.refs

  fun head_target(): (String | None | git.InvalidData) =>
    """
    Read the full symbolic HEAD target from this listing. The server
    can omit the mapping or hide a ref. See Remote.head_target for
    missing and invalid mappings. This method makes no requests.

    Treat the name as untrusted. Before selecting a default branch,
    check for refs/heads/ and compare the IDs of HEAD and the target.
    """
    _remote.head_target()

  fun fetch_pack(
    name: String,
    done: {((git.PackedSnapshot | Failure))} val,
    depth: U16 = 1)
  =>
    """
    Request the listed ID from the original server without another
    discovery. A moved ref can leave that ID unavailable. Use the full
    name or HEAD. Depth defaults to one. Zero requests all history.

    The callback runs once. A missing name gives MissingRef immediately
    on the calling actor. For a listed name, a positive depth without
    shallow support gives Unsupported there too. Otherwise a network
    actor calls done.
    A tag that points to a blob can also give Unsupported after the POST.
    Send each result to your actor.
    """
    match \exhaustive\ _remote.fetch(name, depth)
    | let request: git.Fetch => _server._upload(request, done)
    | let err: git.GitError => done(err)
    end
