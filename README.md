# git

Read Git repositories and prepare branch and tag updates in pure Pony. Work with local repositories, saved packs or HTTPS remotes.

## Status

Unreleased. The API can change. The library supports SHA-1 repositories only.

## Installation

* Clone [ponylang/git](https://github.com/ponylang/git).
* Add `use git = "git"` to your Pony source.
* Run `ponyc -p /path/to/git` in your application directory. Replace `/path/to/git` with the root of the clone.

## Dependencies

The core package uses only the Pony standard library. For HTTPS, add `use https = "git/https"` and use a compiler that includes [the TLS hostname check](https://github.com/ponylang/ponyc/pull/6528). Install OpenSSL 3 or LibreSSL and pass `-Dopenssl_3.0.x` or `-Dlibressl` respectively.

## Usage

To read a file from a self-contained version 2 pack, pass the pack bytes and the full lowercase commit ID.

```pony
use git = "git"

primitive Version
  fun apply(pack: String, revision: String): (String | git.GitError) =>
    match git.ReadPack(pack, revision)
    | let snapshot: git.Snapshot => snapshot.file("VERSION")
    | let err: git.GitError => err
    end
```

See the [examples](examples/) for local repositories and HTTPS.

## API Documentation

Run `make docs` in the clone to generate the API documentation and [guides](guides/). Start at `build/git-docs/docs/index.md`.
