# OCB Mod Template

Shared starting point for future 7 Days to Die mods. The translation
scripts are the master copies; no localization files or game assets
are included yet.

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

From the mod directory, preview all configured languages with:

```bat
path\to\OcbModTemplate\translate.bat --dry-run Config
```

Remove `--dry-run` to translate. The optional path may be a directory
or a `Localization.txt` or `Localization.csv` file; it defaults to
`Config` in the current directory. Directories are searched recursively,
skipping symbolic links and `build` directories. If both localization
files exist in the same directory, the script stops: resolve the
conflict before retrying.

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

For one target language, use the positional source column and DeepL code
followed by the target column and code. `--source` and `--source-code`
can override the positional source:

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

Format placeholders, color markers, escaped line breaks and
`Claim Auto Repair` are protected and checked; an altered or missing
marker aborts that file. Traditional Chinese is requested directly from
DeepL as `ZH-HANT` instead of using ambiguous character conversion.
Language availability depends on the DeepL account and API; unsupported
languages fail explicitly. `koreana` remains excluded from the batch,
as in the original scripts.

## Changelog

### Unreleased

- Migrate the Visual Studio project to SDK-style .NET
- Use MSBuild for batch builds and derive assembly versions from ModInfo.xml
  (GitHub Actions uses its run number as the file-version revision)
