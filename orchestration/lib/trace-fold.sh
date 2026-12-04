#!/bin/bash
# orchestration/lib/trace-fold.sh
# fold_worker_records WORKTREE PROJECT_ROOT: before a worker's worktree is removed, copy its
# Cadence run record (.planning/records/trace.jsonl, trace.1.jsonl, reads*.jsonl) into the
# same files of the main checkout. Cadence writes the record in the worktree (it walks up to
# the first .planning), and `git worktree remove` deletes those ignored files.
#
# Lines merge by ts, stable, main first on a tie. `trace render --phase N` counts events by
# file position and drops everything before a cycle_boundary line, so a plain append would
# put an old worker's events after a newer boundary and count them in the wrong cycle.
# When every worker line sorts after main's last line the merge is a plain append.
#
# Never fails the teardown: a copy problem prints 1 warning line and returns 0.
# Not a Cadence worktree, or no records files: silent no-op.

_trace_fold_merge() { # DST SRC
    perl -e '
        my ($dst, $src) = @ARGV;
        sub slurp { my ($f) = @_; open(my $h, "<", $f) or return (); my @l = <$h>; close $h; chomp @l; return @l; }
        my @main = -e $dst ? slurp($dst) : ();
        my @work = slurp($src);
        my ($seq, @all) = (0);
        for my $set ([0, \@main], [1, \@work]) {
            my $ts = "";
            for my $line (@{$set->[1]}) {
                next unless length $line;
                $ts = $1 if $line =~ /"ts":"([^"]+)"/;
                push @all, [$ts, $seq++, $line];
            }
        }
        @all = sort { $a->[0] cmp $b->[0] || $a->[1] <=> $b->[1] } @all;
        my @kept = grep { length } @main;
        my $n = @kept;
        my $same = 1;
        for my $i (0 .. $n - 1) { $same = 0 if $all[$i][2] ne $kept[$i]; }
        if ($same) {
            open(my $o, ">>", $dst) or exit 1;
            if (-s $dst) { open(my $r, "<", $dst) or exit 1; seek($r, -1, 2); read($r, my $c, 1); print $o "\n" if $c ne "\n"; }
            print $o $_->[2], "\n" for @all[$n .. $#all];
            close $o or exit 1;
        } else {
            open(my $o, ">", "$dst.fold.$$") or exit 1;
            print $o $_->[2], "\n" for @all;
            close $o or exit 1;
            rename("$dst.fold.$$", $dst) or exit 1;
        }
    ' "$1" "$2"
}

fold_worker_records() {
    local worktree="$1" root="$2" src dst f name
    src="$worktree/.planning/records"
    dst="$root/.planning/records"
    [[ -d "$src" ]] || return 0
    local files=()
    for f in "$src"/trace.jsonl "$src"/trace.1.jsonl "$src"/reads*.jsonl; do
        [[ -s "$f" ]] && files+=("$f")
    done
    (( ${#files[@]} )) || return 0
    if ! mkdir -p "$dst" 2>/dev/null; then
        echo "Warning: could not keep the Cadence run record of ${worktree##*/}: cannot create $dst" >&2
        return 0
    fi
    for f in "${files[@]}"; do
        name="${f##*/}"
        _trace_fold_merge "$dst/$name" "$f" 2>/dev/null \
            || echo "Warning: could not keep $name of ${worktree##*/} (copy to $dst failed)" >&2
    done
    return 0
}
