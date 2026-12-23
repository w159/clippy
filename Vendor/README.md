# Vendored code

## GRDB.swift

GRDB 7.12.1 (`ba709ef3c4976c5bde0eea7e997d6a7e31ac1c8d`), copied from
<https://github.com/groue/GRDB.swift>. Clippy encrypts its history with SQLCipher, and
GRDB's README says that SwiftPM projects need an edited copy of GRDB for that.

What differs from upstream:

- `Package.swift` is rewritten: it applies the "GRDB+SQLCipher" edits from upstream's own
  comments and drops the test targets.
- `GRDB/Documentation.docc`, tests and support files are left out.
- No Swift or C source file is changed. `diff -r` against the upstream tag must stay clean:

```bash
git clone --depth 1 --branch v7.12.1 https://github.com/groue/GRDB.swift.git /tmp/grdb
diff -r /tmp/grdb/GRDB Vendor/GRDB.swift/GRDB | grep -v Documentation.docc
diff -r /tmp/grdb/Sources/GRDBSQLCipher Vendor/GRDB.swift/Sources/GRDBSQLCipher
```

To update: copy `GRDB/`, `Sources/GRDBSQLCipher/` and `LICENSE` from the new tag, delete
`Documentation.docc`, compare upstream's `Package.swift` with ours, and run the tests.

## SQLCipher

SQLCipher itself is not vendored. It is Zetetic's official binary package, pinned to an
exact version in `Vendor/GRDB.swift/Package.swift`. Its license must ship with the app, so
`scripts/make-app.sh` copies `SQLCipher-LICENSE.md` into the bundle.
