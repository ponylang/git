use "files"
use git = "../../git"

type _PickInput is (git.CommitInfo, Array[git.TreeLeaf] val)

type _PickObjects is Array[git.GitObject] val

primitive _PickCommit
  fun apply(dir: FilePath, source: git.ObjectId, onto: git.ObjectId)
    : (_PickObjects | git.PathConflict | None | git.GitError | String)
  =>
    (let picked, let edits) =
      match \exhaustive\ _read(dir, source)
      | let input: _PickInput => input
      | let err: git.GitError => return err
      end
    let parent =
      try
        if picked.parents.size() > 1 then error end
        picked.parents(0)?
      else
        return "The source commit must have one parent."
      end
    let base =
      match \exhaustive\ _read(dir, parent)
      | (_, let leaves: Array[git.TreeLeaf] val) => leaves
      | let err: git.GitError => return err
      end
    (let target, let current) =
      match \exhaustive\ _read(dir, onto)
      | let input: _PickInput => input
      | let err: git.GitError => return err
      end
    let merged =
      match \exhaustive\ git.MergeLeaves(base, edits, current)
      | let result: Array[git.TreeLeaf] val => result
      | let conflict: git.PathConflict => return conflict
      | git.InvalidRequest => return git.InvalidRequest
      end
    let trees =
      try git.WriteTree.from_paths(merged) as git.StagedTree
      else return "Cannot build the result tree."
      end
    let author =
      try git.Signature.from_header(picked.author)?
      else return "Cannot reuse the source author."
      end
    let bot =
      try git.Signature("CI Bot", "ci@example.org", 1700000000)?
      else return git.InvalidRequest
      end
    let commit =
      try
        git.CommitTree(
          trees.root.id, [onto], author, picked.message, bot) as git.GitObject
      else
        return "Cannot build the commit. Check the message and size."
      end
    if trees.root.id == target.tree then return None end
    recover val
      Array[git.GitObject] .> push(commit) .> append(trees.objects)
    end

  fun _read(dir: FilePath, id: git.ObjectId): (_PickInput | git.GitError) =>
    let info =
      match \exhaustive\ git.OpenRepository.info(dir, id)
      | let value: git.CommitInfo => value
      | let err: git.GitError => return err
      end
    // The reader follows tags. This command requires the commit itself.
    if info.id != id then return git.InvalidRequest end
    let leaves =
      match \exhaustive\ git.OpenRepository.tree_leaves(dir, info.tree)
      | let result: Array[git.TreeLeaf] val => result
      | let err: git.GitError => return err
      end
    // A flat list loses empty subdirectories.
    match \exhaustive\ git.WriteTree.from_paths(leaves)
    | let rebuilt: git.StagedTree =>
      if rebuilt.root.id != info.tree then return git.InvalidData end
    | git.InvalidRequest => return git.InvalidData
    end
    (info, leaves)
