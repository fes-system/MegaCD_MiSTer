// SPDX-License-Identifier: GPL-3.0-or-later
// Sample the launch option with the BIOS header. Changing the video standard
// also changes the memory clock, so no IO may proceed during a retune.
module fes_region (
    input wire clk_sys, clk_ref, locked, ram_ready, ram_asleep, rom_wait,
    input wire header, cartridge,
    input wire [7:0] country,
    input wire [1:0] mode,
    output reg [1:0] region = 0,
    output wire stalled, sleep_ram,
    output reg cfg_write = 0,
    output reg [5:0] cfg_address = 0,
    output reg [31:0] cfg_data = 0,
    input wire cfg_waitrequest
);
    // Only the PAL bit crosses. Each end holds its bit until the other end
    // has observed it. No clock is needed on clk_sys during reconfiguration.
    reg request_pal = 0, ack_pal = 0;
    (* preserve *) reg ack_meta = 0, ack_sync = 0;
    (* preserve *) reg req_meta = 0, req_sync = 0;
    (* preserve *) reg lock_meta = 0, lock_sync = 0;
    localparam IDLE = 0, DRAIN = 1, SLEEP = 2, RETUNE = 3, RESTART = 4;
    reg [2:0] load = IDLE;
    assign stalled = load != IDLE || !ram_ready;
    assign sleep_ram = load == SLEEP || load == RETUNE;

    // Cartridge headers can encode regions as an ASCII hex mask. Prefer
    // US NTSC (bit 2), then Japanese NTSC (bit 0). A literal E is Europe.
    // The CD BIOS uses the existing single-letter interpretation.
    reg [1:0] automatic_region;
    always @* begin
        case (country)
            "J": automatic_region = 0;
            "U": automatic_region = 1;
            "1", "3", "9", "B": automatic_region = cartridge ? 0 : 2;
            "4", "5", "6", "7", "C", "D", "F": automatic_region = cartridge ? 1 : 2;
            default: automatic_region = 2;
        endcase
    end
    always @(posedge clk_sys) begin
        ack_meta <= ack_pal;
        ack_sync <= ack_meta;
        case (load)
            IDLE: if (header) begin
                region <= mode != 0 ? mode - 2'd1 : automatic_region;
                load <= DRAIN;
            end
            DRAIN: if (!rom_wait) begin
                if (region[1] == request_pal) load <= IDLE;
                else load <= SLEEP;
            end
            SLEEP: if (ram_asleep) begin
                request_pal <= region[1];
                load <= RETUNE;
            end
            RETUNE: if (ack_sync == request_pal) load <= RESTART;
            RESTART: if (ram_ready) load <= IDLE;
        endcase
    end

    localparam READY = 0, PROGRAM = 1, COMMIT = 2, RELOCK = 3;
    reg [1:0] phase = READY;
    reg [2:0] stable = 0;
    always @(posedge clk_ref) begin
        req_meta <= request_pal;
        req_sync <= req_meta;
        lock_meta <= locked;
        lock_sync <= lock_meta;
        case (phase)
            READY: if (req_sync != ack_pal && lock_sync) begin
                cfg_write <= 1;
                cfg_address <= 7;
                cfg_data <= req_sync ? 32'd2201376125 : 32'd2537930535;
                phase <= PROGRAM;
            end
            PROGRAM: if (!cfg_waitrequest) begin
                cfg_address <= 2;
                cfg_data <= 0;
                phase <= COMMIT;
            end
            // The FES PLL adapter uses waitrequest mode by default.
            COMMIT: if (!cfg_waitrequest) begin
                cfg_write <= 0;
                stable <= 0;
                phase <= RELOCK;
            end
            RELOCK: begin
                if (!lock_sync) stable <= 0;
                else if (&stable) begin
                    ack_pal <= req_sync;
                    phase <= READY;
                end else stable <= stable + 1'd1;
            end
        endcase
    end
endmodule
