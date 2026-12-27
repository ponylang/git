# Release git

Agree on a version. Before the first release, update the status in the README. Verify the commit at the tip of `main`. From a fresh clone of `ponylang/git`, tag that commit and push the release tag. For example, to release 0.1.0, run these commands.

```sh
git tag release-0.1.0
git push origin release-0.1.0
```

The release workflow updates the version in the README and creates the version tag. Check the workflow results and the published documentation.
