use strict;
use warnings;
my $sram;
my $count = 0;
while (<>) {
    $sram = /^\s*\(CELLTYPE "hdsram256w512btop"\)/ if /^\s*\(CELLTYPE /;
    if ($sram && /^\s*\((SETUP|HOLD) /) {
        s/\\([='&])/$1/g if /\(COND CEN/ && /WEN/;
        $count += s{\(COND\s+CEN\s*==\s*1'b0\s*&&\s*WEN\s*==\s*1'b([01])\s+\(posedge CK\)\)}
                   {'(COND sdf_' . ($1 ? 'read' : 'write') . " == 1'b1 (posedge CK))"}e;
    }
    print;
}
die "Unexpected PT SRAM check count: $count\n" unless $count == 16512;
print STDERR "Normalized PT SRAM timing check conditions: $count\n";
