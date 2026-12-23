# importer

Copies the orders of a shop into a report: `node bin/import.js shop.json report.json`.

    runImport({ source, sink, limit, signal })

- reads the list of order ids, then every order, at most `limit` (default 3) at the same time
- a read that fails with `error.retry === true` is tried again, 3 tries in all
- an order that cannot be read is skipped and listed in `failed`; the others go on
- the report keeps the order of the list; it is written once, when all are read
- `signal`, an AbortSignal, stops it: nothing new starts, and it rejects with the signal's reason
- the source is closed exactly once in the end, also when something went wrong
