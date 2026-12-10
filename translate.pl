use strict;
use warnings;
use Encode qw(decode encode FB_CROAK);
use File::Basename qw(basename dirname);
use File::Find qw(find);
use File::Spec;
use File::Temp qw(tempfile);
use FindBin qw($Bin);
use Getopt::Long qw(GetOptions);
use HTTP::Request;
use JSON qw(encode_json decode_json);
use LWP::UserAgent;
use Text::CSV;

binmode STDOUT, ':encoding(UTF-8)' or die "Cannot configure standard output\n";
binmode STDERR, ':encoding(UTF-8)' or die "Cannot configure standard error\n";

my ($dry_run, $help, $all, $txt_output, $redo, $source_option, $source_code_option, $path_option);
my ($context_file_option, $glossary_file_option, $target_option, $upload_glossary, $no_glossary);
my ($show_quota, $summary, $initial_usage);
my %summary_totals = (batches => 0, texts => 0, characters => 0, requests => 0);
my %updated_files;
my ($auth_key, $agent, $endpoint, $account_glossary, $glossary_looked_up);
my (@preserve_options, @key_options);
Getopt::Long::Configure('permute', 'no_auto_abbrev', 'no_ignore_case');
GetOptions(
	'dry-run' => \$dry_run,
	'help' => \$help,
	'all' => \$all,
	'txt' => \$txt_output,
	'redo' => \$redo,
	'source=s' => \$source_option,
	'source-code=s' => \$source_code_option,
	'preserve=s@' => \@preserve_options,
	'path=s' => \$path_option,
	'context-file=s' => \$context_file_option,
	'glossary-file=s' => \$glossary_file_option,
	'upload-glossary' => \$upload_glossary,
	'no-glossary' => \$no_glossary,
	'show-quota' => \$show_quota,
	'summary' => \$summary,
	'target=s' => \$target_option,
	'key=s@' => \@key_options,
) or die "Invalid options; use --help for usage\n";
my $usage = <<'USAGE';
Usage: perl translate.pl [options] <source-column> <source-code> <target-column> <target-code> [path]
	   perl translate.pl --all [options] [path]
	   perl translate.pl --upload-glossary [--dry-run] [--glossary-file FILE]
	   perl translate.pl --show-quota

  --show-quota           Only print the remaining account character quota
  --summary              Report translation statistics and before/after quota
  --all                  Translate all configured languages (English source by default)
  --dry-run              Preview without writing files or contacting DeepL
  --txt                  Output Localization.txt instead of Localization.csv
  --redo                 Replace existing translations as well as filling blanks
  --source COLUMN        Use a different source column and its known DeepL code
  --source-code CODE     Override the source DeepL code
  --preserve COLUMN,...  Preserve entire columns; may be repeated
  --path PATH            Directory or localization file to translate
  --context-file FILE    Override automatic per-mod .deepl.ctx discovery
  --glossary-file FILE   Override shared glossary.csv beside this script
  --upload-glossary      Create or update the account glossary named OCB7D2D
  --no-glossary          Explicitly translate without shared terminology
  --target COLUMN        Restrict --all to one configured target language
  --key KEY              Translate only this exact key; may be repeated
  --help                 Show this help

The path defaults to Config and may be a directory or a localization file.
Use either --path or the positional path, not both.
The source column is always preserved. Both file formats in one directory are an error.
USAGE
if ($help) { print $usage; exit 0; }
if ($show_quota) {
	die "--show-quota cannot be combined with translation, glossary, summary or dry-run options\n" if @ARGV || $upload_glossary || $summary || $dry_run || $no_glossary || $txt_output || $redo || defined($path_option) || defined($source_option) || defined($source_code_option) || defined($context_file_option) || defined($glossary_file_option) || defined($target_option) || @preserve_options || @key_options;
	print "Remaining quota: ", remaining_quota(read_usage()), " characters\n";
	exit 0;
}
my ($source_column, $source_code, $target_column, $target_code, $path);
if ($upload_glossary) {
	die "--upload-glossary accepts only --dry-run and --glossary-file\n" if @ARGV || $summary || $no_glossary || $txt_output || $redo || defined($path_option) || defined($source_option) || defined($source_code_option) || defined($context_file_option) || defined($target_option) || @preserve_options || @key_options;
	($source_column, $source_code) = ('english', 'en');
} elsif ($all) {
	die $usage if @ARGV > 1;
	($source_column, $source_code, $path) = ('english', 'en', $ARGV[0]);
} else {
	die $usage unless @ARGV == 4 || @ARGV == 5;
	($source_column, $source_code, $target_column, $target_code, $path) = @ARGV;
}
if (defined $path_option) {
	die "Use either --path or a positional path, not both\n" if defined $path;
	die "Target path must not be empty\n" unless length $path_option;
	$path = $path_option;
}
my %language_codes = (
	english => 'en', german => 'de', latam => 'es', french => 'fr', italian => 'it',
	japanese => 'ja', polish => 'pl', brazilian => 'pt-br', russian => 'ru', turkish => 'tr',
	schinese => 'zh', tchinese => 'zh-hant', spanish => 'es', bulgarian => 'bg', czech => 'cs',
	danish => 'da', greek => 'el', estonian => 'et', finnish => 'fi', hungarian => 'hu',
	indonesian => 'id', lithuanian => 'lt', latvian => 'lv', dutch => 'nl', romanian => 'ro',
	slovak => 'sk', slovenian => 'sl', swedish => 'sv', koreana => 'ko',
);
if (defined $target_option) {
	die "--target requires --all\n" unless $all;
	$target_option = lc $target_option;
	die "Unknown target column $target_option\n" unless exists $language_codes{$target_option};
}
my %selected_keys;
for my $key (@key_options) {
	die "Selected localization key must not be empty\n" unless length $key;
	$selected_keys{$key} = 1;
}
if (defined $source_option) {
	die "Source column must not be empty\n" unless length $source_option;
	$source_column = $source_option;
	$source_code = $source_code_option // $language_codes{lc $source_column};
	die "Unknown source column $source_column; specify --source-code\n" unless defined $source_code;
	$source_code =~ s/-.*\z// unless defined $source_code_option;
} elsif (defined $source_code_option) {
	$source_code = $source_code_option;
}
my %preserve;
for my $option (@preserve_options) {
	for my $column (split /,/, $option, -1) {
		$column =~ s/\A\s+|\s+\z//g;
		die "Preserved column must not be empty\n" unless length $column;
		$preserve{lc $column} = 1;
	}
}
$preserve{lc $source_column} = 1;
$path = 'Config' unless defined $path;
$source_code = uc $source_code;
die "--no-glossary cannot be combined with --glossary-file\n" if $no_glossary && defined $glossary_file_option;
if ($upload_glossary) {
	upload_shared_glossary(read_glossary());
	exit 0;
}
$target_code = uc $target_code unless $all;
die "Invalid language code\n" unless $source_code =~ /\A[A-Z]+(?:-[A-Z0-9]+)*\z/ && ($all || $target_code =~ /\A[A-Z]+(?:-[A-Z0-9]+)*\z/);
die "Target path does not exist: $path\n" unless -e $path;
die "Symbolic link targets are not supported: $path\n" if -l $path;

my $output_extension = $txt_output ? 'txt' : 'csv';
my @files;
if (-f $path) {
	die "Expected a Localization.txt or Localization.csv file: $path\n" unless basename($path) =~ /\ALocalization\.(?:txt|csv)\z/i;
	push @files, $path;
} elsif (-d $path) {
	my %by_directory;
	find({ no_chdir => 1, wanted => sub {
		if (-l $_) { $File::Find::prune = 1 if -d $_; return; }
		if (-d $_ && lc(basename($_)) eq 'build') { $File::Find::prune = 1; return; }
		return unless -f $_ && basename($_) =~ /\ALocalization\.(txt|csv)\z/i;
		my $extension = lc $1;
		my $directory = dirname($File::Find::name);
		my $directory_key = $^O eq 'MSWin32' ? lc $directory : $directory;
		die "Multiple Localization.$extension files in $directory\n" if exists $by_directory{$directory_key}{$extension};
		$by_directory{$directory_key}{$extension} = $File::Find::name;
	} }, $path);
	for my $pair (values %by_directory) {
		push @files, $pair->{$output_extension} // $pair->{$txt_output ? 'csv' : 'txt'};
	}
} else {
	die "Target must be a directory or localization file: $path\n";
}
die "No Localization.txt or Localization.csv files found in $path\n" unless @files;
for my $file (@files) {
	my $directory = dirname($file);
	my $other_extension = basename($file) =~ /\.txt\z/i ? 'csv' : 'txt';
	opendir my $directory_handle, $directory or die "Cannot inspect $directory: $!\n";
	my @other_names = grep { lc($_) eq "localization.$other_extension" } readdir $directory_handle;
	closedir $directory_handle or die "Cannot close $directory: $!\n";
	for my $name (@other_names) {
		my $other = File::Spec->catfile($directory, $name);
		die "Both Localization.txt and Localization.csv exist in $directory; resolve the conflict first\n" if -e $other || -l $other;
	}
}

my $shared_glossary = read_glossary();
my @targets = defined($target_option) ? ($target_option) : $all ? qw(english german latam french italian japanese polish brazilian russian turkish schinese tchinese spanish bulgarian czech danish greek estonian finnish hungarian indonesian lithuanian latvian dutch romanian slovak slovenian swedish) : ($target_column);
my $translated = eval {
	for my $file (sort @files) {
		my ($context, $context_file) = read_context($file);
		print "Context: $context_file\n" if defined $context_file;
		for my $target (@targets) {
			if ($all) {
				$target_column = $target;
				$target_code = uc $language_codes{$target};
			}
			translate_file($file, $context, $shared_glossary);
			$file = output_path($file) unless $dry_run;
		}
	}
	1;
};
my $translation_error = $@;
if ($summary) {
	my $reported = eval { report_summary(!$translated); 1; };
	my $summary_error = $@;
	die $translation_error . "Cannot report final translation usage: $summary_error" unless $reported;
}
die $translation_error unless $translated;

sub output_path {
	my ($file) = @_;
	return $file if basename($file) =~ /\.$output_extension\z/i;
	return File::Spec->catfile(dirname($file), "Localization.$output_extension");
}

sub read_context {
	my ($file) = @_;
	my $context_file = $context_file_option;
	if (defined $context_file) {
		die "Context file must not be empty\n" unless length $context_file;
	} else {
		my $directory = dirname(File::Spec->rel2abs($file));
		while (1) {
			my $candidate = File::Spec->catfile($directory, '.deepl.ctx');
			if (-e $candidate || -l $candidate) { $context_file = $candidate; last; }
			last if -f File::Spec->catfile($directory, 'ModInfo.xml');
			my $parent = dirname($directory);
			last if $parent eq $directory;
			$directory = $parent;
		}
	}
	return unless defined $context_file;
	die "Symbolic link context files are not supported: $context_file\n" if -l $context_file;
	die "Context is not a regular file: $context_file\n" unless -f $context_file;
	open my $input, '<:raw', $context_file or die "Cannot read context file $context_file: $!\n";
	my $raw = do { local $/; <$input> };
	close $input or die "Cannot close context file $context_file: $!\n";
	die "Context file exceeds the DeepL request limit: $context_file\n" if defined($raw) && length($raw) > 120 * 1024;
	my $context = eval { decode('UTF-8', $raw // '', FB_CROAK) };
	die "Invalid UTF-8 in context file $context_file\n" if $@;
	$context =~ s/^\x{FEFF}//;
	die "Empty context file: $context_file\n" unless $context =~ /\S/;
	return ($context, $context_file);
}

sub read_glossary {
	return if $no_glossary;
	my $path = $glossary_file_option // File::Spec->catfile(dirname(File::Spec->rel2abs(__FILE__)), 'glossary.csv');
	die "Glossary file must not be empty\n" unless length $path;
	die "Glossary is not a regular file: $path\n" unless -f $path && !-l $path;
	die "Glossary exceeds 10 MiB: $path\n" if -s $path > 10 * 1024 * 1024;
	open my $input, '<:raw', $path or die "Cannot read glossary $path: $!\n";
	my $csv = Text::CSV->new({ binary => 1, decode_utf8 => 0 }) or die "Cannot initialize glossary parser\n";
	my @rows;
	while (my $row = $csv->getline($input)) {
		my @values = eval { map { decode('UTF-8', $_ // '', FB_CROAK) } @$row };
		die "Invalid UTF-8 in glossary $path\n" if $@;
		push @rows, \@values;
	}
	my ($code, $message) = $csv->error_diag;
	die "Invalid glossary CSV in $path: $message\n" unless $code == 2012;
	close $input or die "Cannot close glossary $path: $!\n";
	die "Empty glossary: $path\n" unless @rows;
	my $header = shift @rows;
	my %columns;
	for my $i (0 .. $#$header) {
		$header->[$i] =~ s/^\x{FEFF}// if $i == 0;
		my $name = lc $header->[$i];
		die "Unknown or duplicate glossary column in $path: $name\n" if exists($columns{$name}) || ($name ne 'key' && !exists($language_codes{$name}));
		$columns{$name} = $i;
	}
	die "Glossary requires Key, english and at least one target language: $path\n" unless exists($columns{key}) && exists($columns{english}) && keys(%columns) >= 3;
	my %keys;
	my @terms;
	for my $row (@rows) {
		next if @$row == 1 && $row->[0] eq '';
		die "Invalid glossary row width in $path\n" if @$row > @$header;
		my $key = $row->[$columns{key}] // '';
		die "Missing or duplicate glossary key in $path: $key\n" if !length($key) || $keys{$key}++;
		for my $name (keys %columns) {
			next if $name eq 'key';
			my $term = $row->[$columns{$name}] // '';
			die "Invalid glossary term in $path (key $key, $name)\n" if $term =~ /[\p{Cc}\p{Zl}\p{Zp}]|\A\s|\s\z/ || length(encode('UTF-8', $term)) > 1024;
		}
		push @terms, $row;
	}
	die "Glossary has no terms: $path\n" unless @terms;
	return { path => $path, columns => \%columns, rows => \@terms };
}

sub glossary_dictionary {
	my ($glossary) = @_;
	return unless defined $glossary;
	if ($source_code ne 'EN' || $target_code eq 'ZH-HANT') {
		print "Shared glossary not applied to $source_column -> $target_column\n";
		return;
	}
	my $columns = $glossary->{columns};
	my @selected;
	for my $pair ([$source_column, $source_code], [$target_column, $target_code]) {
		my ($column, $code) = @$pair;
		$column = lc $column;
		if (!exists $columns->{$column}) {
			my @matching = grep { $_ ne 'key' && uc($language_codes{$_}) eq $code } keys %$columns;
			$column = $matching[0] if @matching == 1;
		}
		if (!exists $columns->{$column}) {
			print "Glossary $glossary->{path}: no $source_column -> $target_column dictionary; translating without one\n";
			return;
		}
		push @selected, $columns->{$column};
	}
	my %terms;
	for my $row (@{$glossary->{rows}}) {
		my ($source, $target) = map { $row->[$_] // '' } @selected;
		next if $source eq '' || $target eq '';
		my $key = lc $source;
		die "Conflicting glossary translations in $glossary->{path}: $source\n" if exists($terms{$key}) && $terms{$key}[1] ne $target;
		$terms{$key} = [$source, $target];
	}
	if (!keys %terms) {
		print "Glossary $glossary->{path}: no populated $source_column -> $target_column terms; translating without one\n";
		return;
	}
	print "Glossary: $glossary->{path} (", scalar(keys %terms), " $source_column -> $target_column terms)\n";
	return join("\n", map { join("\t", @{$terms{$_}}) } sort keys %terms);
}

sub request_body {
	my ($entries, $context, $glossary_id) = @_;
	my %body = (text => [map { $_->{protected} } @$entries], source_lang => $source_code, target_lang => $target_code);
	$body{context} = $context if defined $context;
	$body{glossary_id} = $glossary_id if defined $glossary_id;
	return encode_json(\%body);
}

sub read_key {
	return $auth_key if defined $auth_key;
	if (defined $ENV{DEEPL_AUTH_KEY} && length $ENV{DEEPL_AUTH_KEY}) {
		$auth_key = $ENV{DEEPL_AUTH_KEY};
	} else {
		my $key_file = File::Spec->catfile($Bin, 'translate.key');
		open my $key_handle, '<', $key_file or die "Cannot read DeepL key file; set DEEPL_AUTH_KEY or provide translate.key beside the script\n";
		$auth_key = <$key_handle>;
		close $key_handle or die "Cannot close DeepL key file\n";
	}
	die "DeepL API key is empty\n" unless defined $auth_key;
	$auth_key =~ s/\A\s+|\s+\z//g;
	die "DeepL API key is empty or contains whitespace\n" if !length($auth_key) || $auth_key =~ /\s/;
	$endpoint = $auth_key =~ /:fx\z/i ? 'https://api-free.deepl.com/v2/translate' : 'https://api.deepl.com/v2/translate';
	$agent = LWP::UserAgent->new(timeout => 30, agent => 'OcbModTemplate-Translator/1.0');
	return $auth_key;
}

sub protect_text {
	my ($text) = @_;
	my $prefix = 'OCBPROTECTEDTOKEN';
	$prefix .= 'X' while index($text, $prefix) >= 0;
	my @tokens;
	# Delimit markers so adjacent UI names remain separate glossary words.
	$text =~ s{(Claim Auto Repair|`[^`\r\n]+`|\{\d+\}w/\{\d+\}w|\{\{|\}\}|\{\d+\s*(?:,\s*[+-]?\d+\s*)?(?::[^{}]*)?\}|\[(?:[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?|-)]|\\[nrt\\]|\r\n|\r|\n)}{
		push @tokens, $1;
		'[' . $prefix . ($#tokens) . 'END]';
	}ge;
	return ($text, $prefix, \@tokens);
}

sub restore_text {
	my ($text, $prefix, $tokens, $file, $key) = @_;
	for my $i (0 .. $#$tokens) {
		my $marker = '[' . $prefix . $i . 'END]';
		my $at = index($text, $marker);
		die "Translation changed a protected token in $file (key $key)\n" if $at < 0 || index($text, $marker, $at + length($marker)) >= 0;
		substr($text, $at, length($marker), $tokens->[$i]);
	}
	die "Translation introduced an unexpected protected token in $file (key $key)\n" if index($text, $prefix) >= 0;
	my @original_colors = grep { /\A\[(?:[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?|-)\]\z/ } @$tokens;
	my @translated_colors = $text =~ /(\[(?:[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?|-)\])/g;
	die "Translation changed color tag order in $file (key $key)\n" if join("\0", @original_colors) ne join("\0", @translated_colors);
	return $text;
}

sub api_request {
	my ($method, $url, $body, $retry) = @_;
	my $key = read_key();
	die "DeepL request exceeds 120 KiB\n" if defined($body) && length($body) > 120 * 1024;
	my $request = HTTP::Request->new($method => $url);
	$request->header('Authorization' => "DeepL-Auth-Key $key");
	if (defined $body) {
		$request->header('Content-Type' => 'application/json');
		$request->content($body);
	}
	my $response;
	for my $attempt (0 .. ($retry ? 3 : 0)) {
		++$summary_totals{requests} if $summary && $method eq 'POST' && $url eq $endpoint;
		$response = $agent->request($request);
		last if $response->is_success;
		my $status = $response->code;
		if ($retry && ($status == 429 || $status >= 500 && $status <= 599) && $attempt < 3) {
			warn "DeepL HTTP $status; retrying\n";
			sleep 2 ** $attempt;
			next;
		}
		my $trace = $response->header('X-Trace-ID') // '';
		$trace = '' unless $trace =~ /\A[A-Za-z0-9._:-]{1,128}\z/;
		die "DeepL request failed (HTTP $status)" . (length($trace) ? "; trace $trace" : '') . "\n";
	}
	return $response;
}

sub read_usage {
	read_key();
	(my $url = $endpoint) =~ s{/v2/translate\z}{/v2/usage} or die "Invalid usage endpoint\n";
	my $response = api_request('GET', $url, undef, 1);
	my $data = eval { decode_json($response->content) };
	die "DeepL returned invalid usage JSON\n" if $@ || ref($data) ne 'HASH';
	for my $field (qw(character_count character_limit)) {
		die "DeepL returned invalid usage metadata: $field\n" unless defined($data->{$field}) && !ref($data->{$field}) && $data->{$field} =~ /\A[0-9]+\z/;
	}
	return $data;
}

sub remaining_quota {
	my ($usage) = @_;
	my $remaining = $usage->{character_limit} - $usage->{character_count};
	return $remaining > 0 ? $remaining : 0;
}

sub print_usage {
	my ($label, $usage) = @_;
	print "$label: ", remaining_quota($usage), " characters remaining ($usage->{character_count}/$usage->{character_limit} used)\n";
}

sub report_summary {
	my ($failed) = @_;
	my $label = $dry_run ? 'Dry-run summary' : $failed ? 'Translation summary (failed)' : 'Translation summary';
	my $operation = $dry_run ? 'planned' : 'submitted';
	print "$label: $summary_totals{batches} batches, $summary_totals{texts} texts, $summary_totals{characters} protected source characters $operation (excludes retries); ", scalar(keys %updated_files), " files updated\n";
	if ($dry_run) {
		print "No API calls made; quota not queried\n";
		return;
	}
	print "Translation HTTP attempts (including retries): $summary_totals{requests}\n";
	if (!defined $initial_usage) {
		print "No translation requests sent; no quota readings available\n";
		return;
	}
	my $final_usage = read_usage();
	print_usage('Quota after', $final_usage);
	my $difference = $final_usage->{character_count} - $initial_usage->{character_count};
	if ($difference < 0) {
		print "Account usage counter decreased by ", -$difference, " characters; the billing period may have reset\n";
	} else {
		print "Account usage increased by $difference characters (may include retries or other account activity)\n";
	}
}

sub glossary_url {
	read_key();
	(my $url = $endpoint) =~ s{/v2/translate\z}{/v3/glossaries};
	return $url;
}

sub glossary_json {
	my ($response) = @_;
	my $data = eval { decode_json($response->content) };
	die "DeepL returned invalid glossary JSON\n" if $@ || ref($data) ne 'HASH';
	return $data;
}

sub validate_account_glossary {
	my ($glossary) = @_;
	my $id = $glossary->{glossary_id};
	die "DeepL returned invalid glossary metadata\n" unless defined($id) && !ref($id) && $id =~ /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i && ref($glossary->{dictionaries}) eq 'ARRAY';
	for my $dictionary (@{$glossary->{dictionaries}}) {
		die "DeepL returned invalid dictionary metadata\n" unless ref($dictionary) eq 'HASH' && defined($dictionary->{source_lang}) && defined($dictionary->{target_lang}) && !ref($dictionary->{source_lang}) && !ref($dictionary->{target_lang});
	}
	return $glossary;
}

sub find_account_glossary {
	return $account_glossary if $glossary_looked_up;
	my $data = glossary_json(api_request('GET', glossary_url(), undef, 1));
	die "DeepL returned an invalid glossary list\n" unless ref($data->{glossaries}) eq 'ARRAY';
	my @matches;
	for my $item (@{$data->{glossaries}}) {
		die "DeepL returned invalid glossary metadata\n" unless ref($item) eq 'HASH' && defined($item->{name}) && !ref($item->{name});
		push @matches, $item if $item->{name} eq 'OCB7D2D';
	}
	die "Multiple OCB7D2D glossaries exist; remove or rename duplicates in the DeepL account\n" if @matches > 1;
	$account_glossary = validate_account_glossary($matches[0]) if @matches;
	$glossary_looked_up = 1;
	return $account_glossary;
}

sub shared_glossary_id {
	my ($dictionary) = @_;
	my $glossary = find_account_glossary();
	die "OCB7D2D glossary is not installed; run translate.bat --upload-glossary\n" unless defined $glossary;
	my ($target) = split /-/, $target_code;
	my @matching = grep { uc($_->{source_lang}) eq 'EN' && uc($_->{target_lang}) eq $target } @{$glossary->{dictionaries}};
	die "OCB7D2D has no EN -> $target dictionary; run translate.bat --upload-glossary\n" unless @matching == 1;
	my $count = scalar split /\n/, $dictionary;
	my $remote_count = $matching[0]{entry_count};
	die "OCB7D2D terminology changed; run translate.bat --upload-glossary\n" unless defined($remote_count) && !ref($remote_count) && $remote_count =~ /\A[0-9]+\z/ && $remote_count == $count;
	print "Using account glossary OCB7D2D\n";
	return $glossary->{glossary_id};
}

sub upload_shared_glossary {
	my ($glossary) = @_;
	my @dictionaries;
	my %targets;
	for my $column (sort keys %{$glossary->{columns}}) {
		next if $column eq 'key' || $column eq 'english' || $column eq 'tchinese';
		$target_column = $column;
		$target_code = uc $language_codes{$column};
		my $entries = glossary_dictionary($glossary);
		next unless defined $entries;
		my ($target) = split /-/, lc $target_code;
		die "Duplicate glossary target language: $target\n" if $targets{$target}++;
		my $dictionary = { source_lang => 'en', target_lang => $target, entries => $entries, entries_format => 'tsv' };
		die "Glossary dictionary exceeds the request limit\n" if length(encode_json($dictionary)) > 120 * 1024;
		push @dictionaries, $dictionary;
	}
	die "No uploadable glossary dictionaries\n" unless @dictionaries;
	my $body = encode_json({ name => 'OCB7D2D', dictionaries => \@dictionaries });
	die "Shared glossary exceeds the request limit\n" if length($body) > 120 * 1024;
	if ($dry_run) {
		print "Would upload/update OCB7D2D with ", scalar(@dictionaries), " dictionaries; no API calls made\n";
		return;
	}
	my $existing = find_account_glossary();
	if (defined $existing) {
		for my $dictionary (@dictionaries) {
			api_request('PUT', glossary_url() . '/' . $existing->{glossary_id} . '/dictionaries', encode_json($dictionary), 1);
		}
		print "Updated OCB7D2D (", scalar(@dictionaries), " dictionaries)\n";
	} else {
		validate_account_glossary(glossary_json(api_request('POST', glossary_url(), $body, 0)));
		print "Installed OCB7D2D (", scalar(@dictionaries), " dictionaries)\n";
	}
}

sub request_batch {
	my ($entries, $context, $glossary_id) = @_;
	read_key();
	if ($summary) {
		if (!defined $initial_usage) {
			$initial_usage = read_usage();
			print_usage('Quota before', $initial_usage);
		}
		++$summary_totals{batches};
		$summary_totals{texts} += @$entries;
		$summary_totals{characters} += length($_->{protected}) for @$entries;
	}
	my $response = api_request('POST', $endpoint, request_body($entries, $context, $glossary_id), 1);
	my $data = eval { decode_json($response->content) };
	die "DeepL returned invalid JSON\n" if $@ || ref($data) ne 'HASH';
	my $translations = $data->{translations};
	die "DeepL returned an unexpected number of translations\n" unless ref($translations) eq 'ARRAY' && @$translations == @$entries;
	for my $i (0 .. $#$entries) {
		my $item = $translations->[$i];
		die "DeepL returned an invalid translation\n" unless ref($item) eq 'HASH' && defined($item->{text}) && !ref($item->{text}) && length($item->{text});
		$entries->[$i]{translation} = restore_text($item->{text}, $entries->[$i]{prefix}, $entries->[$i]{tokens}, $entries->[$i]{file}, $entries->[$i]{key});
	}
}

sub translate_file {
	my ($file, $context, $glossary) = @_;
	open my $input, '<:raw', $file or die "Cannot read $file: $!\n";
	my $original = do { local $/; <$input> };
	close $input or die "Cannot close $file: $!\n";
	die "Empty localization file: $file\n" unless defined($original) && length($original);
	open my $stream, '<:raw', \$original or die "Cannot parse $file: $!\n";
	my $csv = Text::CSV->new({ binary => 1, decode_utf8 => 0 }) or die "Cannot initialize CSV parser\n";
	my @records;
	while (1) {
		my $start = tell $stream;
		my $fields = $csv->getline($stream);
		if (!defined $fields) {
			my ($code, $message) = $csv->error_diag;
			die "Invalid CSV in $file: $message\n" unless $code == 2012;
			last;
		}
		my $end = tell $stream;
		my $raw = substr($original, $start, $end - $start);
		my $eol = $raw =~ /(\r\n|\n|\r)\z/ ? $1 : '';
		my @values;
		for my $field (@$fields) {
			my $value = defined($field) ? $field : '';
			my $decoded = eval { decode('UTF-8', $value, FB_CROAK) };
			die "Invalid UTF-8 in $file\n" if $@;
			push @values, $decoded;
		}
		push @records, { values => \@values, raw => $raw, eol => $eol };
	}
	close $stream or die "Cannot close parser for $file\n";
	die "Missing CSV header in $file\n" unless @records;
	my $headers = $records[0]{values};
	my %indices;
	for my $i (0 .. $#$headers) {
		my $name = $headers->[$i];
		$name =~ s/^\x{FEFF}// if $i == 0;
		die "Empty or duplicate CSV header in $file\n" if !length($name) || exists $indices{lc $name};
		$indices{lc $name} = $i;
	}
	die "Missing Key or source column in $file\n" unless exists $indices{key} && exists $indices{lc $source_column};
	for my $column (keys %preserve) {
		die "Unknown preserved column $column in $file\n" unless exists $indices{$column} || exists $language_codes{$column};
	}
	my $source_index = $indices{lc $source_column};
	my $key_index = $indices{key};
	my $width = scalar @$headers;
	my $new_column = !exists $indices{lc $target_column};
	my $target_index = $new_column ? $width : $indices{lc $target_column};
	my $destination = output_path($file);
	my $protected_language = $preserve{lc $target_column};
	my @pending;
	my %seen_keys;
	for my $record (@records[1 .. $#records]) {
		my $values = $record->{values};
		next if @$values == 1 && $values->[0] eq '';
		my $row_key = $values->[$key_index] // '';
		die "Too many CSV fields in $file (key $row_key; expected $width, got " . scalar(@$values) . ")\n" if @$values > $width;
		die "Missing localization key in $file\n" if $row_key eq '';
		die "Duplicate localization key in $file: $row_key\n" if $seen_keys{$row_key}++;
		next if %selected_keys && !exists $selected_keys{$row_key};
		my $source = $values->[$source_index] // '';
		my $target = $values->[$target_index] // '';
		next if $protected_language || $source eq '' || (!$redo && $target ne '');
		my ($protected, $prefix, $tokens) = protect_text($source);
		push @pending, { record => $record, protected => $protected, prefix => $prefix, tokens => $tokens, file => $file, key => $row_key };
	}
	for my $key (sort keys %selected_keys) {
		die "Selected localization key not found in $file: $key\n" unless exists $seen_keys{$key};
	}
	my $operation = $protected_language ? 'preserved' : $redo ? 'to redo' : 'missing';
	print "$file: ", scalar(@pending), " $operation $target_column translations", ($destination ne $file ? "; output $destination" : ''), ($dry_run ? " (dry run)" : ''), "\n";
	return if !@pending && $destination eq $file;

	my $dictionary = @pending ? glossary_dictionary($glossary) : undef;
	my $glossary_id = defined($dictionary) ? '00000000-0000-0000-0000-000000000000' : undef;
	my @batches;
	my @batch;
	for my $entry (@pending) {
		my @candidate = (@batch, $entry);
		my $body = request_body(\@candidate, $context, $glossary_id);
		if (@candidate > 50 || length($body) > 120 * 1024) {
			die "A translation plus its context in $file exceeds the DeepL request limit\n" unless @batch;
			push @batches, [@batch];
			@batch = ($entry);
			$body = request_body([$entry], $context, $glossary_id);
			die "A translation plus its context in $file exceeds the DeepL request limit\n" if length($body) > 120 * 1024;
		} else {
			@batch = @candidate;
		}
	}
	push @batches, [@batch] if @batch;
	if ($dry_run) {
		if ($summary) {
			$summary_totals{batches} += @batches;
			$summary_totals{texts} += @pending;
			$summary_totals{characters} += length($_->{protected}) for @pending;
		}
		return;
	}
	$glossary_id = shared_glossary_id($dictionary) if defined $dictionary;
	request_batch($_, $context, $glossary_id) for @batches;
	for my $entry (@pending) {
		$entry->{record}{values}[$target_index] = $entry->{translation};
		$entry->{record}{changed} = 1;
	}
	if ($new_column && @pending) {
		push @$headers, $target_column;
		$records[0]{changed} = 1;
		for my $record (@records[1 .. $#records]) {
			next if @{$record->{values}} == 1 && $record->{values}[0] eq '';
			$record->{values}[$target_index] //= '';
			$record->{changed} = 1;
		}
	}

	my ($output, $temporary) = tempfile('.localization-XXXXXXXX', DIR => dirname($file), UNLINK => 1);
	binmode $output, ':raw' or die "Cannot configure temporary file for $file: $!\n";
	for my $record (@records) {
		my $raw = $record->{raw};
		if ($record->{changed}) {
			my @values = map { encode('UTF-8', defined($_) ? $_ : '', FB_CROAK) } @{$record->{values}};
			$csv->combine(@values) or die "Cannot serialize CSV in $file\n";
			$raw = $csv->string . $record->{eol};
		}
		print {$output} $raw or die "Cannot write temporary file for $file: $!\n";
	}
	my $mode = (stat $file)[2];
	die "Cannot read permissions for $file: $!\n" unless defined $mode;
	chmod($mode & 07777, $temporary) or die "Cannot set permissions for $file: $!\n";
	close $output or die "Cannot finish temporary file for $file: $!\n";
	open my $current_handle, '<:raw', $file or die "Cannot recheck $file: $!\n";
	my $current = do { local $/; <$current_handle> };
	close $current_handle or die "Cannot close $file: $!\n";
	die "Localization file changed during translation: $file\n" unless defined($current) && $current eq $original;
	if ($destination eq $file) {
		rename $temporary, $file or die "Cannot replace $file: $!\n";
	} else {
		link $temporary, $destination or die "Cannot create $destination without overwriting an existing file: $!\n";
		unlink $file or die "Created $destination but cannot remove original $file: $!\n";
		unlink $temporary or die "Cannot remove temporary file $temporary: $!\n";
	}
	$updated_files{File::Spec->rel2abs($destination)} = 1 if $summary;
}

1;
