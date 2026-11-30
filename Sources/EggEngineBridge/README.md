# Chinese engine integration

EggIME uses the public McBopomofo C++ engine from fixed commit
`18e2060dd5d0b511753ad79a8fe0d112e944f1af` through a C ABI implemented in
`Bridge.mm`. The vendored engine files retain their original MIT notices and
are not taken from the installed Zing application.

`ChineseEngine.swift` owns the opaque C handle and serializes calls with a lock.
Each `HEEngineCopy...JSON` result is an allocated UTF-8 C string; the caller must
release it with `HEEngineFreeString`. No Objective-C or C++ type crosses the
public C header. Swift never takes ownership of a native grid node.

## State and selection

- `state.readings` contains the grid's reading units; cursor positions are
  reading indices, rather than UTF-8 byte or displayed string offsets.
- `state.nodes` contains the current highest-scoring segmentation. A node's
  `span` is its number of reading units, and `reading` is joined with `-`.
- `state.text` is the concatenation of the walked node values.
- `candidates()` preserves the upstream order: longer overlapping spans first,
  then the node's score-ranked alternatives. `EngineCandidate.index` identifies
  that candidate within the current list.
- `selectCandidate(at:pinned:)` does not move the cursor. The default is a
  manual, high-score override. `pinned:false` uses the top-unigram-score soft
  override for suggestions and does not mark the node as a manual pin.
- `restore(readings:pinned:cursor:)` uses node-start reading indices as pin keys
  and the selected complete node text as pin values. Invalid readings are
  rejected before mutating the old grid. Out-of-range cursors are clamped.
- `setPreferenceBoosts(_:)` adds finite reading/value preference scores through
  a separate language-model decorator. Both the grid and `lookup` use the
  adjusted scores. Updating or clearing preferences rebuilds the current
  readings and restores manual pins and cursor; preferences never become
  manual pins. Invalid JSON types and nonfinite numbers are rejected.
- `associatedPhrases(prefix:readings:)` returns complete phrases including the
  prefix, such as `輸入法` for `輸`, not just the continuation `入法`.

## User vocabulary

The original `userPhrasesURL` and `excludedURL` are retained by the native
handle; `reloadVocabulary()` re-reads them without changing the files. Both
upstream `phrase reading-with-hyphens` lines and plain phrase lines are accepted.
Plain user phrases first use a whole-phrase reverse reading and otherwise use
each character's highest-scoring reading. This is a best-effort pronunciation;
polyphonic custom phrases can use explicit readings for precision.

Plain excluded phrases load all existing whole-phrase readings when available.
An inferred result must consist of Bopomofo symbols, tones, and separators;
dictionary control keys such as `_letter_h` are not mistaken for pronunciation.
Unresolvable lines produce line-number diagnostics without logging personal
phrase contents. Changes rebuild the composing grid and restore valid manual
pins. A removed, no-longer-readable composing unit clears the grid and records
a diagnostic instead of leaving an invalid lattice.

The backing buffers remain owned by the handle because the upstream user
dictionary stores `std::string_view` references into them.

## Dictionary and macros

`EggIMECore/Resources/Data` contains data generated in an isolated build from the
same pinned upstream commit using `make data.txt associated-phrases-v2.txt`.
`PROVENANCE.json` records file sizes and SHA-256 digests. MIT and libtabe
attributions are bundled alongside the generated data.

The macro converter handles the upstream current/yesterday/tomorrow date,
weekday, ROC date, Chinese calendar date, Japanese era, year, Ganzhi, zodiac,
time, and time-zone tokens using Foundation. Dates use the local time zone.
An unknown token remains visible as its literal `MACRO@...` value and is
reported once to the local log and diagnostic collection. The integration
subclass restores such tokens after the upstream model's unsupported-macro
filter; no vendored upstream file is patched.

## Validation

`ChineseEngineTests.swift` uses Swift Testing and covers composition, invalid
reading rejection, multi-character candidates, manual and soft overrides,
cursor insertion, Backspace and forward deletion, atomic restore, Codable
round trips, associated phrases, plain/explicit vocabulary, exclusion and
reload, macro expansion, unknown macro preservation, and missing-model failure.
Temporary vocabulary and synthetic dictionaries are created under the system
temporary directory and removed after each test. Tests do not read the existing
Zing personal vocabulary or preferences.
