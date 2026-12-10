# OCB Mod Template

Shared starting point for future 7 Days to Die mods. The translation
scripts are the master copies; the included item and localization are
examples, and no game assets are included.

## Git configuration

The root `.gitignore` excludes build artifacts, local translation data,
`.key` files and `.env`. The Unity project's `.gitignore` keeps its
package manifest and shared settings while excluding generated files.
The root `.gitattributes` sets text line endings and marks common binary
assets. Root `package*.json*` files are ignored as local tooling files.

## Example Harmony mod

`ModTemplate` is a minimal 7 Days to Die V3.4 code mod. Its `InitMod`
logs `OCB Harmony Patch: ModTemplate` and applies Harmony patches in the
assembly; no example patches are installed by default. Custom code
requires Easy Anti-Cheat to be disabled.

Open `ModTemplate.sln` in Visual Studio or run `00-CompileModule.bat`
to build `ModTemplate.dll` with MSBuild (`MSB7D2D` must be on PATH for the batch).
The Visual Studio project requires a .NET SDK
and .NET Framework 4.8 reference assemblies (for example, from the targeting
pack). Set `PATH_7D2D_MANAGED` to the game's managed assemblies to override
the default path, which expects this mod in the game's `Mods` directory.
It automatically includes C# files under `Harmony` and files under `Config`;
Unity project sources are excluded. Building copies the DLL to the mod root
unless `/p:SkipModAssemblyCopy=true` is set. `ModInfo.xml` supplies assembly and
informational versions; the file-version revision is zero locally and
`GITHUB_RUN_NUMBER` when `GITHUB_ACTIONS=true`. Batch arguments are forwarded
to MSBuild, and failed builds return a nonzero exit code without pausing.

Run `01-CreateRelease.bat` after building, optionally passing a version:

```bat
01-CreateRelease.bat 0.1.0
```

The archive is written under `build` with a `ModTemplate` root folder.
It includes `ModInfo.xml`, `README.md`, the DLL and any `Config`,
`Resources` or `UIAtlases` directories. Files named `.env` and files
ending in `.key` are excluded. The default archive version is
`snapshot`; versions must start with a letter or digit and contain only
letters, digits, dots, underscores or hyphens. The version does not
change ModInfo. If packaging fails, inspect the staging directory under
`build` before removing it and retrying. Rename the mod, assembly, class
and release settings for a new project.

## GitHub Actions

Pushes to `master`, `develop` and `main` build and package the mod. Version
tags also create a draft release. Configure the `OCBTOKEN` repository
secret with read access to the private `OCB7D2D/OCB7D2DCI` dependencies.

## Example item

`Config/items.xml` contains a commented-out item based on the game's
wood resource. Remove the surrounding comment to enable it. Its name
and description are in `Config/Localization.csv`; update both keys when
renaming the item. The example uses the game's wood icon.

## Unity example project

Open `Unity/ModTemplate` with Unity 2022.3.62f2, the version used by
7 Days to Die V3.4. The project includes the game's tags and layers, linear
color space and the built-in render pipeline. Unity resolves the four
Git packages in `Packages/manifest.json` when the project opens; these
follow their `upm@master` branches. Replace them with versioned branches
if a project needs reproducible package versions.

The `Assets/Examples` folder contains generated sample textures and
configured assets. Select an asset in Unity and use its Inspector:

- `SplitExample`: [Texture Splitter][splitter] divides the sample
  albedo into four 64x64 textures with **Create split textures**.
- `ChannelsExample`: [Texture Channel Packer][channels] combines the
  sample mask channels, inverts blue and sets alpha to 255. Click
  **Create Packed Texture** to generate a 128x128 PNG.
- `MicroSplatExample`: [MicroSplat Array Packer][array] combines the
  sample albedo, normal and masks into one-layer 128x128 arrays. Click
  **Generate Texture2D Array** to create the three array assets.
- `BundleExample`: [Unity Asset Exporter][exporter] includes the sample
  albedo and exports to `Resources/ModTemplate.unity3d`. Click
  **Export unity3d resource** to build it; change the output path for
  your own mod.

Generated textures and arrays appear beside their configuration assets.
They are examples, not game content; replace the inputs and bundle
contents for your own mod. Source textures are readable, uncompressed
and have mipmaps so the tools can process them.

## Automated localizations

Install Perl with `Text::CSV`, `JSON` and `LWP::UserAgent` (including
HTTPS support). The scripts use the DeepL API and send source text to
DeepL; requests may consume your account's quota. Review generated
translations before committing them.

Keep the DeepL API key private. Either set the `DEEPL_AUTH_KEY`
environment variable or place it alone in `translate.key` next to
`translate.pl`. The key file is ignored by Git; never commit or share
it. The API Free or Pro endpoint is selected from the key type. A dry
run does not read the key or contact DeepL.

### Quota and optional summaries

```bat
path\to\OcbModTemplate\translate.bat --show-quota
path\to\OcbModTemplate\translate.bat --summary --redo Config
path\to\OcbModTemplate\translate.bat --summary --dry-run Config
```

`--show-quota` is a standalone, read-only account-usage query. It prints
only the remaining account character quota and exits without discovering
localizations, reading a glossary or translating anything. It cannot be
combined with translation options, `--summary` or `--dry-run`.
`perl translate.pl --show-quota` works without a localization directory.
The wrapper's implicit `--all` is accepted but does not start translation.

`--summary` opts into quota readings immediately before the first actual
translation request and after the run, including failed translation runs.
It reports batches, texts, protected source characters, distinct files
updated and HTTP attempts including retries. Source totals exclude retry
submissions; the observed account-usage change may include retries and
other account activity, or cross a billing-period reset. It is not an
exact per-run billing attribution. Usage-query failures are reported as
errors, even if translated files have already been written.

Dry-run summaries show planned work without API calls. Runs with no
translation requests do not query quota. Without `--summary`, normal
translation runs make no additional usage requests. `--summary` is not
an upload-glossary option. These reporting options do not authorize any
additional translation work.

### Shared terminology glossary

The shared UTF-8 `glossary.csv` beside the master script stores curated
item, skill and perk names. `vanilla:` keys identify V3.4 localization
keys; their translations are copied verbatim from the game's
`Data\Config\Localization.csv`, including all 12 target languages.
Mod-prefixed keys identify 23 mod display names translated across the
same 12 target languages. These were reviewed for meaning and compactness,
not certified by native speakers. Traditional Chinese values are stored
locally but remain excluded from account glossary enforcement, as below.

Curate names across mod localizations, item/block definitions, recipes
and perk/crafting-skill references. Prefer actual display names, repeated
mod item names and named crafting materials. Reuse base item names in
recipe and schematic names; add distinct terms for separately crafted
objects such as the lawn tractor's chassis and assembly components.
Exclude generic UI actions, paint/demo labels, internal helper blocks
and unverified overhaul-only perk names. Do not turn an arbitrary
machine-generated wording into a mandatory term: distinguish terrain
leveling from XP leveling and electrical wind generators from grain
mills. `Car alternator` uses the compact German name `Lichtmaschine`.

Install the glossary once per DeepL account, from any working directory:

```bat
path\to\OcbModTemplate\translate.bat --upload-glossary
```

This creates one multilingual account glossary named **OCB7D2D**. Rerun
the same command after updating `glossary.csv`: existing dictionaries
are replaced, not merged, so removed terms disappear from those pairs.
The glossary ID stays unchanged. Additional remote dictionaries are
left untouched; only pairs present in the local file are used.
`perl path\to\OcbModTemplate\translate.pl --upload-glossary` also works,
without `--all` or a localization directory. Add `--dry-run` to validate
and preview installation without reading credentials or calling DeepL.
An interrupted update can leave some pairs updated; rerun to finish.
Glossary uploads use literal tab-separated terms, not CSV quoting. If
installed with the older CSV-quoted TSV writer, upload again with the
corrected script to prevent literal quotation marks in translations.

Normal translation runs look up OCB7D2D once and reuse it; they never
upload or delete glossaries. Missing installations, duplicate names,
missing dictionaries and mismatched term counts stop with instructions
to install/update. Changes that keep the same term count cannot be
detected from remote metadata, so rerun the upload command after every
glossary edit. No account-specific IDs or credentials are committed.
The parent Mods wrapper finds the same glossary beside the master script,
while retaining its existing authentication-key location.

English-source translations use the available native dictionaries,
including Korean when explicitly selected. Simplified Chinese uses the
shared `ZH` dictionary. Traditional Chinese remains a separate `ZH-HANT`
translation target, but does **not** use the glossary, avoiding mixed
scripts. Its vanilla terms remain in the local file for reference.
Non-English sources and target languages absent from the glossary
translate normally, with an explicit notice. Pass `--no-glossary` to
opt out entirely, or `--glossary-file FILE` to use another local source
when uploading or translating against this same account glossary.

The CSV header is `Key` followed by known localization language columns;
`english` and at least one target column are required. Keys must be
unique. Empty locale cells are skipped, while conflicting translations
for the same source phrase are errors. Keep entries to names and short
phrases, not descriptions. DeepL may inflect preferred terms to fit the
sentence; glossary use does not guarantee byte-identical grammar.
Per-mod `.deepl.ctx` still supplies mechanics and disambiguation.

Copying vanilla terms is local and uses no translation quota. Uploading
or replacing dictionaries does not translate their contents or add them
to each translation's source-character charge. Ordinary source-text
translation still consumes quota at the account's normal rates; an
English-to-German-only verification avoids regenerating other languages.
See [DeepL glossary management](https://developers.deepl.com/docs/customize/managing-glossaries)
and [usage limits](https://developers.deepl.com/docs/resources/usage-limits).

From the mod directory, preview all configured languages with:

```bat
path\to\OcbModTemplate\translate.bat --dry-run Config
```

If the shared `translate.pl` wrapper is installed in the parent Mods
folder, it discovers the master script and accepts a target path:

```bat
perl ..\translate.pl --all --dry-run --path Config
```

When using that wrapper, `translate.key` belongs beside the wrapper,
not the master script. Never commit or share the key.

Remove `--dry-run` to translate. The optional path may be a directory
or a `Localization.txt` or `Localization.csv` file; it defaults to
`Config` in the current directory. It can also be given explicitly with
`--path`, for example `--path "C:\Mods\MyMod\Config"`. Do not combine
`--path` with a positional path. Directories are searched recursively,
skipping symbolic links and `build` directories. If both localization
files exist in the same directory, the script stops: resolve the
conflict before retrying.

### Per-mod translation context

Put a plain UTF-8 `.deepl.ctx` file in each mod's root. The translator
searches upward from each localization file and uses the nearest context,
including the directory containing `ModInfo.xml`, but never above it.
Files without context retain the previous behavior. Nested contexts can
specialize an addon's terminology without changing the shared script.
The selected context path is printed, including during dry runs.

Describe the mod and ambiguous terms in complete sentences, preferably
in the source language. For an electricity mod, explain that "charge"
means charging batteries, "grid" means an electrical network, and
"consumers" are powered devices, not shoppers or consumable goods.
Context helps disambiguation; it is not a guarantee of exact terminology.
DeepL glossaries are the stronger option for enforcing particular terms.

To choose another file, for example when translating from German:

```bat
path\to\OcbModTemplate\translate.bat --source german ^
  --context-file .deepl-german.ctx --dry-run Config
```

The file's contents are sent to DeepL as the `context` parameter with
every batch. Context is not translated and its characters are not billed,
but it counts toward the request-size limit. Keep it concise and never
include credentials or confidential information. Empty, unreadable or
invalid UTF-8 context files are errors, not silently ignored. No context
file is required for existing mods; `.deepl.ctx` can be committed as
ordinary, non-secret mod documentation. See [DeepL's context parameter](https://developers.deepl.com/api-reference/translate/request-translation).

By default, output is `Localization.csv`: an input TXT file is moved
to CSV even when no translations are needed. Use `--txt` to output
`Localization.txt` instead, moving a CSV input to TXT. V3.4 loads mod
localization from `Localization.csv`, not `Localization.txt`.
Conversion never overwrites an existing destination; it requires
hard-link support on the target filesystem. If removing the original
fails after creating the destination, both files remain and the script
reports an error.

Only missing translations are filled by default. To regenerate existing
translations from English while preserving manually maintained German,
run:

```bat
path\to\OcbModTemplate\translate.bat --redo --preserve german Config
```

To use German as the source and preserve English as well:

```bat
path\to\OcbModTemplate\translate.bat --redo --source german ^
  --preserve english Config
```

The source column is always preserved. `--preserve` protects entire
columns, including empty cells; repeat it or pass comma-separated column
names. A preserved name must be a known language or a column in each
file, so misspellings fail rather than risk overwriting translations.
A blank source cell leaves its target unchanged, even with `--redo`.
Column names are case-insensitive. Known source columns select their
DeepL codes automatically; for another column, provide both
`--source COLUMN` and `--source-code CODE`.

For a German-only review pass from English, keep the other languages
untouched with:

```bat
path\to\OcbModTemplate\translate.bat --redo --target german Config
```

`--target COLUMN` restricts the batch's all-language mode to one known
language. Unknown target names are errors; they never fall back to all
languages. To retry only problematic entries, repeat `--key KEY`:

```bat
path\to\OcbModTemplate\translate.bat --redo --target german ^
  --key exampleTitle --key exampleDescription Config
```

Keys are exact and must exist in each selected localization file. Use a
single file path when retrying keys that do not occur in every file.
Duplicate localization keys are errors. Target and key selection also
work with `--dry-run`, without reading credentials or making requests.
Only text sent for the selected language and keys consumes translation
quota; context characters are not billed.

Alternatively, use the positional source column and DeepL code followed
by the target column and code. `--source` and `--source-code` can override
the positional source:

```bat
perl path\to\OcbModTemplate\translate.pl english en french fr ^
  --source german --redo --dry-run Config
```

The batch invokes `translate.pl --all`; both accept the same options.
Use `translate.bat --help` or run the Perl script with `--help` to list
them. The all-language mode includes English when another source is
selected. `--dry-run` reports planned translations and output paths
without moving files, reading the key or contacting DeepL. The batch
stops at the first error.

Existing values, metadata columns and unchanged records are preserved;
extra fields or malformed CSV are errors. Each file is written only
after its translations and output have been validated. Earlier languages
or files can already have been changed or moved if a later request
fails, so review the diff before committing. Retrying after a failed
request may consume additional quota.

Format placeholders, current/maximum watt readings such as `{0}w/{1}w`,
color markers, escaped line breaks, backtick-delimited literals and
`Claim Auto Repair` are protected and checked; an altered or missing marker
aborts that file. Protected markers have word boundaries
so adjacent colored UI names can still match glossary terms. Reserve
backticks for literal technical identifiers; use ordinary quotation marks
for UI names that should be translated. Traditional Chinese is requested
directly from DeepL as `ZH-HANT` instead of using ambiguous character conversion.
Language availability depends on the DeepL account and API; unsupported
languages fail explicitly. `koreana` remains excluded from the batch,
as in the original scripts.

## Changelog

### Version 0.1.0

- Add GitHub Actions build and release workflow
- Migrate the Visual Studio project to SDK-style .NET
- Rebuild when ModInfo.xml changes in Visual Studio or MSBuild
- Use MSBuild for batch builds and derive assembly versions from ModInfo.xml
  (GitHub Actions uses its run number as the file-version revision)
- Initial Harmony, localization and Unity project examples

[splitter]: https://github.com/OCB7D2D/UnityTextureSplitter
[channels]: https://github.com/OCB7D2D/UnityTextureChannelPacker
[array]: https://github.com/OCB7D2D/UnityMicroSplatArrayPacker
[exporter]: https://github.com/OCB7D2D/UnityAssetExporter
