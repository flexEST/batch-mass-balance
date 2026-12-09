use v5.30;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);
use FindBin;
use JSON::PP qw(encode_json decode_json);
use IPC::Open3;
use Symbol qw(gensym);

my $cli = "$FindBin::Bin/../bin/batch-mass-balance";

sub run {
    my ($path, @flags) = @_;
    my $err = gensym;
    my $pid = open3(my $stdin, my $out, $err, $^X, $cli, @flags, $path);
    close $stdin;
    local $/;
    my ($stdout, $stderr) = (scalar(<$out>) // '', scalar(<$err>) // '');
    waitpid $pid, 0;
    return ($? >> 8, $stdout, $stderr);
}
sub fixture {
    my (%override) = @_;
    return {
        lot => 'A', stage => 'prep', balance_tolerance => {amount => '0', unit => 'mg'},
        yield_target_bps => 10000, yield_tolerance_bps => 0,
        measurements => {
            inputs => [{id => 'in', mass => {amount => '1', unit => 'kg'}}],
            outputs => [{id => 'out', mass => {amount => '1000', unit => 'g'}}],
            planned_waste => [], scrap => [],
        },
        %override,
    };
}
sub from_stages {
    my (@stages) = @_;
    my ($fh, $path) = tempfile(UNLINK => 1);
    print {$fh} encode_json({ stages => \@stages });
    close $fh;
    return run($path, '--json');
}
sub report {
    my (@stages) = @_;
    my ($exit, $out, $error) = from_stages(@stages);
    return ($exit, decode_json($out), $error);
}
subtest 'demo reports distinct outcomes for three lot/stages' => sub {
    my ($exit, $out, $error) = run("$FindBin::Bin/../examples/production.json", '--json');
    my $d = decode_json($out);
    is($exit, 1, 'investigation required');
    is($error, '', 'no CLI errors');
    is_deeply($d->{summary}, {balanced=>1, variance=>1, needs_measurement=>1}, 'one of each');
    is($d->{stages}[1]{variance_mg}, '600000', '600 g missing');
    is_deeply($d->{stages}[2]{unknown}, [{group=>'scrap',id=>'spillage'}], 'missing input is actionable');
    ok(!defined($d->{stages}[2]{totals_mg}{scrap}), 'unknown total stays null');
    is($d->{stages}[2]{yield_status}, 'within_tolerance', 'yield can still be evaluated');
};
subtest 'zero tolerance and mixed units yield exact strings' => sub {
    my ($exit, $d) = report(fixture());
    is($exit, 0, 'clean run');
    is($d->{stages}[0]{variance_mg}, '0', 'exact balance');
    is($d->{stages}[0]{yield_bps_floor}, '10000', '100%');
    like(encode_json($d->{stages}[0]{totals_mg}), qr/"inputs":"1000000"/, 'mass JSON stays a string');
};
subtest 'inclusive residual threshold preserves direction' => sub {
    my $a = fixture(balance_tolerance => {amount=>'1',unit=>'mg'}, yield_tolerance_bps=>1);
    $a->{measurements}{outputs}[0]{mass}{amount} = '1000.001';
    my ($exit, $d) = report($a);
    is($exit, 0, 'negative residual exactly within tolerance');
    is($d->{stages}[0]{variance_mg}, '-1', 'negative denotes excess output');
};
subtest 'yield comparison uses unrounded ratio' => sub {
    my $a = fixture(yield_target_bps=>3333);
    $a->{measurements}{inputs}[0]{mass} = {amount=>'3', unit=>'g'};
    $a->{measurements}{outputs}[0]{mass} = {amount=>'1', unit=>'g'};
    $a->{measurements}{scrap} = [{id=>'discard', mass=>{amount=>'2',unit=>'g'}}];
    my ($exit, $d) = report($a);
    is($exit, 1, 'actual 3333.33.. is not 3333');
    is($d->{stages}[0]{yield_bps_floor}, '3333', 'display is floored');
    is($d->{stages}[0]{balance_status}, 'within_tolerance', 'yield is independent of closure');
    is($d->{stages}[0]{yield_status}, 'out_of_tolerance', 'not rounded before evaluation');
};
subtest 'zero input distinguished from zero measured output' => sub {
    my $a = fixture();
    $a->{measurements}{$_}[0]{mass}{amount} = '0' for qw(inputs outputs);
    my ($exit, $d) = report($a);
    is($exit, 1, 'no yield ratio');
    is($d->{stages}[0]{yield_status}, 'zero_input', 'zero denominator');
    is($d->{stages}[0]{totals_mg}{outputs}, '0', 'measured zero is not null');
};
subtest 'large quantities do not overflow machine integers' => sub {
    my $a=fixture();
    $a->{measurements}{$_}[0]{mass}={amount=>'999999999999999999.000001',unit=>'kg'} for qw(inputs outputs);
    my ($exit,$d)=report($a);
    is($exit,0,'large exact match');
    is($d->{stages}[0]{totals_mg}{inputs}, '999999999999999999000001', 'exact integer milligrams');
};
subtest 'unsupported precision and ambiguous numeric amounts rejected' => sub {
    my $a=fixture();
    $a->{measurements}{outputs}[0]{mass}={amount=>'0.001',unit=>'mg'};
    my ($exit,$out,$error)=from_stages($a);
    is($exit,2,'sub-mg rejected');
    is($out,'','no partial report');
    like($error,qr/whole milligrams/,'pinpoints error');
    $a->{measurements}{outputs}[0]{mass}={amount=>1000,unit=>'g'};
    ($exit,$out,$error)=from_stages($a);
    is($exit,2,'amounts must be strings');
};
subtest 'duplicate lot/stage and same-stage measurement ids rejected' => sub {
    my ($exit,$out,$error)=from_stages(fixture(),fixture());
    is($exit,2,'duplicate stage rejected');
    like($error,qr/duplicate lot\/stage/,'stage error');
    my $a=fixture();
    $a->{measurements}{scrap}=[{id=>'out',mass=>undef}];
    ($exit,$out,$error)=from_stages($a);
    is($exit,2,'duplicate measurement rejected across roles');
    like($error,qr/duplicate measurement id/,'measurement error');
};
subtest 'sort stable by lot and stage' => sub {
    my ($exit, $d) = report(fixture(lot=>'Z'),fixture(stage=>'setup'),fixture());
    is($exit,0,'all pass');
    is_deeply([map { "$_->{lot}/$_->{stage}" } @{$d->{stages}}], ['A/prep','A/setup','Z/prep'], 'stable order');
};
done_testing;
