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

my ($dry_run, $help, $all, $txt_output, $redo, $source_option, $source_code_option);
my @preserve_options;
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
) or die "Invalid options; use --help for usage\n";
my $usage = <<'USAGE';
Usage: perl translate.pl [options] <source-column> <source-code> <target-column> <target-code> [path]
	   perl translate.pl --all [options] [path]

  --all                  Translate all configured languages (English source by default)
  --dry-run              Preview without writing files or contacting DeepL
  --txt                  Output Localization.txt instead of Localization.csv
  --redo                 Replace existing translations as well as filling blanks
  --source COLUMN        Use a different source column and its known DeepL code
  --source-code CODE     Override the source DeepL code
  --preserve COLUMN,...  Preserve entire columns; may be repeated
  --help                 Show this help

The path defaults to Config and may be a directory or a localization file.
The source column is always preserved. Both file formats in one directory are an error.
USAGE
if ($help) { print $usage; exit 0; }
my ($source_column, $source_code, $target_column, $target_code, $path);
if ($all) {
	die $usage if @ARGV > 1;
	($source_column, $source_code, $path) = ('english', 'en', $ARGV[0]);
} else {
	die $usage unless @ARGV == 4 || @ARGV == 5;
	($source_column, $source_code, $target_column, $target_code, $path) = @ARGV;
}
my %language_codes = (
	english => 'en', german => 'de', latam => 'es', french => 'fr', italian => 'it',
	japanese => 'ja', polish => 'pl', brazilian => 'pt-br', russian => 'ru', turkish => 'tr',
	schinese => 'zh', tchinese => 'zh-hant', spanish => 'es', bulgarian => 'bg', czech => 'cs',
	danish => 'da', greek => 'el', estonian => 'et', finnish => 'fi', hungarian => 'hu',
	indonesian => 'id', lithuanian => 'lt', latvian => 'lv', dutch => 'nl', romanian => 'ro',
	slovak => 'sk', slovenian => 'sl', swedish => 'sv', koreana => 'ko',
);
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

my $auth_key;
my $agent;
my $endpoint;
my @targets = $all ? qw(english german latam french italian japanese polish brazilian russian turkish schinese tchinese spanish bulgarian czech danish greek estonian finnish hungarian indonesian lithuanian latvian dutch romanian slovak slovenian swedish) : ($target_column);
for my $file (sort @files) {
	for my $target (@targets) {
		if ($all) {
			$target_column = $target;
			$target_code = uc $language_codes{$target};
		}
		translate_file($file);
		$file = output_path($file) unless $dry_run;
	}
}

sub output_path {
	my ($file) = @_;
	return $file if basename($file) =~ /\.$output_extension\z/i;
	return File::Spec->catfile(dirname($file), "Localization.$output_extension");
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
	$text =~ s{(Claim Auto Repair|\{\{|\}\}|\{\d+\s*(?:,\s*[+-]?\d+\s*)?(?::[^{}]*)?\}|\[(?:[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?|-)]|\\[nrt\\]|\r\n|\r|\n)}{
		push @tokens, $1;
		$prefix . ($#tokens) . 'END';
	}ge;
	return ($text, $prefix, \@tokens);
}

sub restore_text {
	my ($text, $prefix, $tokens, $file, $key) = @_;
	for my $i (0 .. $#$tokens) {
		my $marker = $prefix . $i . 'END';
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

sub request_batch {
	my ($entries) = @_;
	my $key = read_key();
	my $body = encode_json({ text => [map { $_->{protected} } @$entries], source_lang => $source_code, target_lang => $target_code });
	my $request = HTTP::Request->new(POST => $endpoint);
	$request->header('Authorization' => "DeepL-Auth-Key $key", 'Content-Type' => 'application/json');
	$request->content($body);
	my $response;
	for my $attempt (0 .. 3) {
		$response = $agent->request($request);
		last if $response->is_success;
		my $status = $response->code;
		if (($status == 429 || $status >= 500 && $status <= 599) && $attempt < 3) {
			warn "DeepL HTTP $status; retrying\n";
			sleep 2 ** $attempt;
			next;
		}
		my $trace = $response->header('X-Trace-ID') // '';
		$trace = '' unless $trace =~ /\A[A-Za-z0-9._:-]{1,128}\z/;
		die "DeepL request failed (HTTP $status)" . (length($trace) ? "; trace $trace" : '') . "\n";
	}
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
	my ($file) = @_;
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
	for my $record (@records[1 .. $#records]) {
		my $values = $record->{values};
		next if @$values == 1 && $values->[0] eq '';
		my $row_key = $values->[$key_index] // '';
		die "Too many CSV fields in $file (key $row_key; expected $width, got " . scalar(@$values) . ")\n" if @$values > $width;
		die "Missing localization key in $file\n" if $row_key eq '';
		my $source = $values->[$source_index] // '';
		my $target = $values->[$target_index] // '';
		next if $protected_language || $source eq '' || (!$redo && $target ne '');
		my ($protected, $prefix, $tokens) = protect_text($source);
		push @pending, { record => $record, protected => $protected, prefix => $prefix, tokens => $tokens, file => $file, key => $row_key };
	}
	my $operation = $protected_language ? 'preserved' : $redo ? 'to redo' : 'missing';
	print "$file: ", scalar(@pending), " $operation $target_column translations", ($destination ne $file ? "; output $destination" : ''), ($dry_run ? " (dry run)" : ''), "\n";
	return if !@pending && $destination eq $file;

	my @batches;
	my @batch;
	for my $entry (@pending) {
		my @candidate = (@batch, $entry);
		my $body = encode_json({ text => [map { $_->{protected} } @candidate], source_lang => $source_code, target_lang => $target_code });
		if (@candidate > 50 || length($body) > 120 * 1024) {
			die "A translation in $file exceeds the DeepL request limit\n" unless @batch;
			push @batches, [@batch];
			@batch = ($entry);
			$body = encode_json({ text => [$entry->{protected}], source_lang => $source_code, target_lang => $target_code });
			die "A translation in $file exceeds the DeepL request limit\n" if length($body) > 120 * 1024;
		} else {
			@batch = @candidate;
		}
	}
	push @batches, [@batch] if @batch;
	return if $dry_run;
	request_batch($_) for @batches;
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
}
