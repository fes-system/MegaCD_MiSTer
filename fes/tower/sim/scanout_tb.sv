// SPDX-License-Identifier: GPL-3.0-or-later
// Native 320x224 output, with the console's yellow backdrop showing
// through whenever the adapter misses a dot. The pause models backpressure
// on a live DDRAM command, not a measurement of one particular bus trace.
module scanout_tb;
    bit clk, reset, hblank, vblank, valid, fb;
    bit [15:0] address, wdata;
    wire ce, overlay, frame, start_line, pointer, sample, ready;
    wire [14:0] colour;
    wire [15:0] display_addr, display_q, draw_addr, draw_d, draw_q;
    wire [7:0] line;
    wire [1:0] draw_we;
    wire draw_rd, draw_space, draw_valid, line_ready, underrun;
    wire [28:0] ddram_addr;
    wire [7:0] ddram_burstcnt, ddram_be;
    wire ddram_rd, ddram_we;
    wire [63:0] ddram_din;
    localparam [14:0] GREEN=15'h03e0, YELLOW=15'h03ff, WHITE=15'h7fff;
    tower_video display(
        .clk, .reset, .tick(1'b1), .pal(1'b0), .valid, .wr(1'b1), .address, .wdata,
        .lanes(2'b11), .palette_sel(1'b0), .framebuffer_sel(fb), .overwrite(1'b0),
        .ready, .rdata(), .hblank, .vblank, .base_ce(1'b0), .foreground(1'b0),
        .pixel_ce(ce), .overlay, .colour, .frame, .start_line, .line, .pointer, .sample,
        .display_addr, .display_q, .line_ready, .draw_addr, .draw_d, .draw_we, .draw_rd,
        .draw_space, .draw_valid, .draw_q
    );

    reg [63:0] ram [0:32767];
    reg [14:0] cursor;
    integer left, stall, pauses, y, b;
    bit other;
    wire pause_other = other && ddram_rd && ddram_addr[14];
    wire ddram_busy = stall != 0 || pause_other;
    tower_buffers buffers(
        .clk, .reset_n(!reset), .frame, .start_line, .line, .display_addr, .pointer,
        .sample, .display_q, .line_ready, .underrun, .draw_addr, .draw_d, .draw_we,
        .draw_space, .draw_rd, .draw_valid, .draw_q, .ddram_busy, .ddram_addr,
        .ddram_burstcnt, .ddram_rd, .ddram_we, .ddram_din, .ddram_be,
        .ddram_dout(ram[cursor]), .ddram_dout_ready(left != 0)
    );

    // Every accepted read returns one beat per clock. Hold the first
    // request following blanking on row 149 for 958 extra clocks.
    wire [110:0] command = {ddram_rd,ddram_we,ddram_addr,ddram_burstcnt,ddram_be,
                            ddram_we ? ddram_din : 64'd0};
    reg [110:0] held;
    bit waiting;
    always @(posedge clk) begin
        if (reset) begin
            left <= 0;
            stall <= 0;
            pauses <= 0;
            waiting <= 0;
            other <= 0;
        end else begin
            if (start_line && y == 224) other <= 1;
            if ((start_line && line == 149) || (valid && fb && y == 225)) stall <= 958;
            if (waiting && command !== held) $fatal(1,"changed stalled command");
            if (left != 0) begin
                left <= left - 1;
                cursor <= cursor + 1'd1;
            end
            if (ddram_rd || ddram_we) begin
                if (left || ddram_rd == ddram_we || ddram_addr[28:15] != 14'h0c00 || !ddram_burstcnt ||
                    ddram_addr[13:0] + ddram_burstcnt > 16384) $fatal(1,"bad command");
                if (ddram_busy) begin
                    if (pause_other) other <= 0;
                    stall <= pause_other ? 957 : stall - 1;
                    pauses <= pauses + 1;
                    waiting <= 1;
                    held <= command;
                end else begin
                    waiting <= 0;
                    if (ddram_rd) begin
                        cursor <= ddram_addr[14:0];
                        left <= ddram_burstcnt;
                    end else begin
                        if (ddram_burstcnt!=1 || !ddram_be) $fatal(1,"bad write");
                        for (b=0;b<8;b=b+1)
                            if (ddram_be[b]) ram[ddram_addr[14:0]][8*b+:8]<=ddram_din[8*b+:8];
                    end
                end
            end
        end
    end

    function automatic [14:0] picture(input integer x);
        picture = x % 160 >= 48 && x % 160 < 64 ? WHITE : x < 160 ? GREEN : YELLOW;
    endfunction
    task automatic step;
        #1; clk = 1; #1; clk = 0;
    endtask
    task automatic put(input bit memory, input [15:0] addr, data);
        fb=memory; valid=1; address=addr; wdata=data;
        #1;
        if (ready!==1) $fatal(1,"expected one-cycle write");
        step();
        valid=0; fb=0;
    endtask
    integer x, errors, dots, file;
    reg [14:0] got;
    initial begin
        for (x=0; x<32768; x=x+1) ram[x]=0;
        for (x=0; x<64; x=x+1) ram[x]={4{16'd256}};
        for (x=0; x<320; x=x+1) ram[64+x/4][16*(x%4)+:16]={1'b0,picture(x)};
        for (x=160; x<240; x=x+1) ram[x]={4{16'h7c00}};
        reset=1; vblank=1; hblank=1;
        repeat (4) step();
        reset=0;
        put(0,0,2);
        step();
        vblank=0;
        dots=0; errors=0; file=0;
        if ($test$plusargs("dump")) file=$fopen("scanout.rgb","wb");
        for (y=0; y<228; y=y+1) begin
            hblank=1;
            case (y)
                224: begin
                    // First line of a new frame. Only the hidden bank stalls.
                    if (file) $fclose(file);
                    file=0;
                    vblank=1; repeat (2) step(); vblank=0;
                    repeat (860) step();
                end
                225: begin
                    // A queued write to the hidden bank cannot block scanout.
                    put(1,0,256);
                    repeat (859) step();
                end
                226: begin
                    // Replace a prefetched descriptor on the fence itself,
                    // switch back and insist on the new blue line.
                    step();
                    if (!frame || !start_line) $fatal(1,"late FS setup");
                    put(1,2,640);
                    put(0,5,0);
                    put(0,0,2);
                    repeat (856) step();
                end
                default: repeat (860) step();
            endcase
            hblank=0;
            for (x=0; x<320; x=x+1) begin
                #1;
                if (ce!==1 || line!==y%224) $fatal(1,"dot %0d row %0d",x,y);
                got = overlay ? colour : YELLOW;
                if (file) $fwrite(file,"%c%c%c",{got[4:0],got[4:2]},
                                  {got[9:5],got[9:7]},{got[14:10],got[14:12]});
                if (overlay!==1 || got!==(y>=226 ? 15'h7c00 : picture(x))) begin
                    if (!errors) $display("First difference row=%0d dot=%0d overlay=%b",y,x,overlay);
                    errors=errors+1;
                end
                dots=dots+1;
                step();
                if (y==225 && x==319) begin
                    put(0,0,0);
                    put(0,5,1);
                    repeat (5) step();
                end else if (y==226 && x==319) begin
                    // This time, write the descriptor a few clocks before
                    // the fence. The prefetched row is already stale.
                    put(0,0,0);
                    put(0,5,1);
                    step();
                    put(1,3,640);
                    put(0,5,0);
                    step();
                    put(0,0,2);
                end else repeat (7) begin
                    #1;
                    if (ce!==0) $fatal(1,"extra dot");
                    step();
                end
            end
        end
        if (dots!=72960 || pauses!=3*958 || errors || underrun!==0)
            $fatal(1,"dots=%0d stalls=%0d wrong=%0d underrun=%b",dots,pauses,errors,underrun);
        $display("PASS %0d direct dots with %0d stalled clocks",dots,pauses);
        $finish;
    end
endmodule
