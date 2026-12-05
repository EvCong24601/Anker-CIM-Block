// Positive scenario ordering, random regression and bookkeeping checks; includes an
// independent primitive sweep and a watchdog.
// This file is included inside the parent TB module scope and is not a stand-alone
// compilation unit.
// Shared signals/counters are declared in the parent TB; do not add a module or any
// extra begin/end scope.

initial begin : stimulus
  int w_value, a_value, primitive_expected, ba;
  logic [1023:0] row;
  logic [511:0] activation;
  logic [31:0] random_control;
  logic [7:0] address;
  logic station;
  logic [2:0] precision;
  logic [1:0] phase;
  if ($value$plusargs("SEED=%d", random_state)) begin
  end
  if ($value$plusargs("NEGATIVE=%s", negative_case)) negative_mode = 1;
  // Generate a real asynchronous assertion edge even if the functional
  // clock gate remains closed throughout reset_n.
  #1 reset_n = 0;
  case_description = "exhaustive-2x4-primitive";

  for (int sw = 0; sw < 2; sw++)
  for (int sa = 0; sa < 2; sa++)
  for (int w = 0; w < 4; w++)
  for (int a = 0; a < 16; a++) begin
    display_case($sformatf("2x4-primitive weight_signed=%0d act_signed=%0d w=%0d a=%0d", sw, sa, w, a));
    mul_sw = (sw != 0);
    mul_sa = (sa != 0);
    mul_w = w[1:0];
    mul_a = a[3:0];
    w_value = (sw && w >= 2) ? w - 4 : w;
    a_value = (sa && a >= 8) ? a - 16 : a;
    primitive_expected = w_value * a_value;
    #1;
    if ($signed(mul_product) != primitive_expected) $fatal(1, "TB: 2x4 primitive mismatch");
    primitive_count++;
  end
  @(negedge clock);
  reset_n = 1;
  if (negative_mode) run_negative(negative_case);

  // All 256 rows, including boundary addresses, with consecutive writes.
  case_description = "all-256-rows/consecutive-preload";
  for (int i = 0; i < 256; i++) begin
    case (i)
      0: row = '0;
      1: row = '1;
      2: row = {128{8'haa}};
      3: row = {128{8'h88}};
      4: row = {128{8'h80}};
      5: row = {128{8'h77}};
      6: row = {128{8'h7f}};
      default: row = random_row();
    endcase
    write_row(i[7:0], row);
  end
  // Immediate first read after last write, then consecutive reuse.
  case_description = "immediate-read-after-write/Hold-reuse";
  send_phase(6, 0, 0, 15, 255, 1, padded_activation('1, 6));
  send_phase(6, 1, 0, 15, 255, 0, padded_activation('1, 6));

  // All precision/sign/phase/OC-mask combinations, back-to-back.
  case_description = "exhaustive-precision-sign-phase-OC-mask";
  for (int p = 0; p < 7; p++)
  for (int sg = 0; sg < 2; sg++)
  for (int ph = 0; ph < activation_bits(p) / 4; ph++)
  for (int mask = 0; mask < 16; mask++) begin
    activation = padded_activation(random_activation(), p);
    send_phase(p[2:0], ph[1:0], (sg != 0), mask[3:0], 8'(p * 16 + mask), 1, activation);
  end
  // Explicit unsigned maximum and signed minimum patterns.
  case_description = "unsigned-maximum/signed-minimum";
  send_phase(5, 0, 0, 15, 1, 1, padded_activation('1, 5));
  send_phase(5, 1, 0, 15, 1, 0, padded_activation('1, 5));
  send_phase(6, 3, 1, 15, 4, 1, padded_activation({128{4'h8}}, 6));
  send_phase(0, 0, 1, 15, 2, 1, {128{4'h8}});
  send_phase(2, 0, 1, 15, 3, 1, padded_activation({128{4'h8}}, 2));

  // Exercise every ordered precision transition with no bubble, under
  // refresh and Hold reuse. Poison unused high bits instead of padding zero.
  case_description = "ACT-bank-gating/all-precision-transitions/upper-bit-poison";
  for (int refresh = 0; refresh < 2; refresh++)
  for (int src = 0; src < 7; src++)
  for (int dst = 0; dst < 7; dst++) begin
    send_phase(3'(src), 0, 1, 15, 24, 1, random_activation());
    send_phase(3'(dst), 0, 1, 15, 24, 1'(refresh), random_activation());
  end
  drain();

  // Nonzero upper ACT must contribute in W2/W4, including after W8.
  // The integer oracle checks every full-row result and exact two-edge timing.
  case_description = "full-row-ACT/precision-switch/upper-bank-capture";
  for (int p = 0; p < 7; p++) begin
    send_phase(5, 0, 0, 1, 1, 1, '0);
    send_phase(3'(p), 0, 0, 1, 1, 0, {{96{4'h2}}, 128'b0});
    send_phase(3'(p), 0, 1, 1, 1, 0, {{96{4'h3}}, {32{4'h2}}});
    send_phase(3'(p), 0, 0, 1, 1, 0, {128{4'h4}});
  end
  drain();

  // Switch weight precision, sign and phase on each issue to check that the
  // shared correction mode follows the CSA rows through the n+1 boundary.
  case_description = "CPA-correction/precision-sign-phase/II1";
  for (int p = 0; p < 7; p++) begin
    for (int ph = 0; ph < activation_bits(p)/4; ph++) begin
      send_phase(3'(p), 2'(ph), 1, 15, 1, 1, random_activation());
      send_phase(3'((p+1)%7), 0, 0, 4'b0001 << ((p+ph)%4), 1, 0, random_activation());
      send_phase(3'(p), 2'(ph), 1, 15, 1, 0, random_activation());
      send_phase(3'(p), 2'(ph), 0, 15, 1, 0, random_activation());
    end
  end
  drain();
  $display("PASS cpa_correction_mode gating=%0d mode_transitions=64 II=1", CLOCK_GATING);

  // Refresh a retained row without consumers, then immediately reuse it
  // in another precision. The first active issue must capture all W2 ACT.
  case_description = "ACT-bank-gating/no-consumer-then-reuse";
  send_phase(5, 1, 1, 15, 5, 1, random_activation(), 4'h0);
  send_phase(3, 0, 0, 15, 5, 0, random_activation(), 4'h0);
  send_phase(1, 1, 1, 15, 5, 0, random_activation(), 4'h5);
  send_phase(5, 0, 0, 15, 5, 0, random_activation());
  drain();

  // Hold preserves masked-off OC data and ignores zero-mask refreshes.
  case_description = "Hold-preservation/zero-compute-mask";
  send_phase(3, 0, 1, 1, 5, 1, padded_activation(random_activation(), 3));
  send_phase(3, 1, 1, 15, 5, 0, padded_activation(random_activation(), 3));
  send_phase(7, 3, 1, 0, 6, 1, random_activation());
  send_phase(6, 3, 1, 13, 5, 0, padded_activation(random_activation(), 6));
  drain();

  // A completing refresh survives a zero-mask or ren=0 input. Ensure a
  // different old Hold cannot conceal a dropped refresh.
  case_description = "refresh-completion/zero-mask/idle-input-poison";
  send_phase(5, 0, 0, 15, 1, 1, padded_activation('1, 5));
  send_phase(7, 3, 1, 0, 255, 1, '0);
  send_phase(5, 1, 0, 15, 1, 0, padded_activation('1, 5));
  send_phase(3, 0, 1, 3, 5, 1, padded_activation(random_activation(), 3));
  idle_cycle();
  // Poison live inputs during the accepted request's computation. The
  // registered request must still complete and refresh Row5 correctly.
  cim_idata = '0;
  cim_raddr = 8'd254;
  cim_station = 0;
  cim_precision = 7;
  cim_signed_en = 0;
  cim_phase = 3;
  cim_oc_mask = 15;
  send_phase(3, 1, 1, 15, 5, 0, padded_activation(random_activation(), 3));
  drain();
  // Known unused upper ACT bits must not enter the arithmetic.
  case_description = "unused-upper-ACT-bits";
  send_phase(5, 0, 0, 15, 6, 1, '1);

  // A regular read changes the retained SRAM output and its reuse tag.
  case_description = "SRAM-output-reuse/ordinary-read-row-switch";
  drain();
  read_row(12);
  send_phase(0, 0, 0, 15, 12, 0, random_activation());
  drain();
  read_row(11);
  send_phase(0, 0, 0, 15, 11, 0, random_activation());
  send_phase(0, 0, 0, 15, 12, 1, random_activation());
  drain();

  // Independent consecutive requests with bubbles and dynamic controls.
  case_description = "random-back-to-back/bubbles/dynamic-controls";
  for (int i = 0; i < 2000; i++) begin
    // The preceding request was driven at a falling edge, not yet
    // accepted. Wait for that acceptance before choosing a reuse row.
    // The next drive is still the immediately following falling edge.
    @(posedge clock);
    #2;
    random_control = random_word();
    if (random_control[3:0] == 0) idle_cycle();
    else begin
      precision = 3'(random_control % 7);
      ba = activation_bits(int'(precision));
      phase = 2'((random_control >> 8) % (ba / 4));
      station = random_control[12] || !(reference_hold_valid || pending_refresh);
      // At the next acceptance edge the pending refresh, if any,
      // commits and supersedes the old Hold address.
      address = station ? random_control[23:16] : pending_refresh ? pending_hold_address : reference_hold_address;
      activation = padded_activation(random_activation(), int'(precision));
      send_phase(precision, phase, random_control[13], random_control[7:4], address, station, activation);
    end
  end
  drain();

  // Earliest SRAM write at n+2 coexists with the previous compute result.
  case_description = "earliest-legal-write-after-drain";
  send_phase(5, 0, 0, 15, 255, 1, padded_activation('1, 5));
  idle_cycle();
  write_row(255, {128{8'h12}});
  write_row(254, {128{8'h34}});
  send_phase(5, 0, 0, 15, 254, 1, padded_activation('1, 5));
  send_phase(5, 0, 0, 15, 255, 1, padded_activation('1, 5));
  drain();

  // Interrupt valid transactions asynchronously, retaining SRAM rows.
  case_description = "inflight-reset_n/SRAM-retention";
  for (int i = 0; i < 6; i++) send_phase(4, i[1:0], 1, 15, 200, 1, padded_activation(random_activation(), 4));
  async_reset();
  send_phase(4, 3, 1, 15, 200, 1, padded_activation(random_activation(), 4));
  send_phase(4, 0, 0, 15, 200, 0, padded_activation(random_activation(), 4));
  drain();
  // Reset also works with an idle, stopped functional clock gate.
  display_case("regular-raw-read/idle-clock-gate");
  @(negedge clock);
  sram_ren   = 1;
  sram_raddr = 8'd254;
  @(posedge clock);
  #(0.8ns + 1ps);
  if (sram_rdata !== reference_memory[254]) $fatal(1, "TB: regular raw read mismatch");
  @(negedge clock);
  sram_raddr = 8'd255;
  #1;
  if (sram_rdata !== reference_memory[254]) $fatal(1, "TB: SRAM read changed before its sampling edge");
  @(posedge clock);
  #0.4ns;
  sram_raddr = 8'd254;  // Change live pins after sampling and before DOUT updates.
  #(0.4ns - 1ps);
  if (sram_rdata !== reference_memory[254]) $fatal(1, "TB: SRAM read changed before its clock-to-output delay");
  #2ps;
  if (sram_rdata !== reference_memory[255]) $fatal(1, "TB: synchronous back-to-back read mismatch");
  @(negedge clock);
  sram_ren = 0;
  async_reset();
  reset_sram_retention();
  // This low pulse begins and ends between clock edges, cancelling an issue.
  send_phase(0, 0, 0, 15, 0, 1, '1);
  async_reset(1);
  send_phase(0, 0, 0, 15, 0, 1, '1);
  drain();
  @(posedge clock);
  #2;
  if (expected_valid != 0 || accepted_count != result_count + cancelled_count)
    $fatal(1, "TB: outstanding or lost transactions at finish");
  $display("PASS clock_gating=%0d primitive=%0d accepted=%0d results=%0d cancelled=%0d bubbles=%0d zero_mask=%0d",
           CLOCK_GATING, primitive_count, accepted_count, result_count, cancelled_count, bubble_count,
           zero_mask_count);
  $finish;
end
initial begin
  #2000000;
  $fatal(1, "TB: timeout");
end
