// SPDX-License-Identifier: GPL-3.0-or-later
// Two 128 KiB framebuffers at 30000000..3003ffff in the shell's grant.
// Two 64-bit-wide rows per bank. A line descriptor plus 81 beats cover the
// longest 320-pixel direct-colour line, including an unaligned first pixel.
// The requester starts prefetch during horizontal blanking and keeps all
// live drawing requests stable until accepted. DDRAM writes have one beat.
module tower_buffers (
    input wire clk, reset_n,
    input wire frame, start_line,
    input wire [7:0] line,
    input wire [15:0] display_addr,
    input wire pointer, sample,
    output wire [15:0] display_q,
    output wire line_ready,
    output logic underrun,

    input wire [15:0] draw_addr, draw_d,
    input wire [1:0] draw_we,
    output wire draw_space,
    input wire draw_rd,
    output logic draw_valid,
    output logic [15:0] draw_q,
    input wire ddram_busy,
    output logic [28:0] ddram_addr,
    output logic [7:0] ddram_burstcnt,
    output logic ddram_rd, ddram_we,
    output wire [63:0] ddram_din,
    output wire [7:0] ddram_be,
    input wire [63:0] ddram_dout,
    input wire ddram_dout_ready
);
    localparam [2:0] IDLE=0, REQUEST=1, RESPONSE=2;
    localparam [1:0] TABLE=0, LINE=1, CPU=2;
    localparam [7:0] LENGTH=81;
    function automatic [15:0] part(input [63:0] value, input [1:0] lane);
        part = value[16*lane+:16];
    endfunction
    function automatic [28:0] address(input bank, input [13:0] offset);
        address = {14'h0c00,bank,offset};
    endfunction
    logic [2:0] state;
    logic [1:0] source;
    logic [28:0] read_addr;
    logic [7:0] count, remaining;
    logic [1:0] lane;
    logic bank, second, pending;
    logic [7:0] row;
    logic [6:0] dest;
    logic [15:0] descriptor0, descriptor1;
    wire [15:0] first = frame ? descriptor1 : descriptor0;
    logic [1:0] ready;
    assign line_ready = ready[frame];

    // Both banks can be selected late in blanking. Publish each bank as
    // soon as it is complete, then spend the active line fetching the next
    // row of the displayed bank into the opposite page of the line RAM.
    logic page, fill_page, ahead, saved, saved_bank;
    logic [7:0] saved_row;
    logic [15:0] saved_descriptor;
    wire [7:0] following = row + 8'd1;
    task automatic request_table(input logic which, input logic [7:0] number);
        begin
            state<=REQUEST;
            source<=TABLE;
            bank<=which;
            read_addr<=address(which,{8'b0,number[7:2]});
            lane<=number[1:0];
            count<=8'd1;
        end
    endtask

    // Each draw strobe accompanied by space commits one word. A write
    // fence at the start of blanking bounds contention with auto fill.
    logic [34:0] fifo [0:255];
    logic [34:0] front;
    logic front_valid;
    logic [8:0] put, take, fence;
    wire [34:0] item = {~frame,draw_addr,draw_we,draw_d};
    wire [8:0] used = put-take;
    assign draw_space = used < 9'd254;
    wire update = |draw_we;
    wire accept = update && draw_space;
    // The scan reads, including the lookahead, are behind the previous
    // write fence. A write accepted since then can still be queued. Track
    // it at acceptance so the other bank need not wait for the queue.
    logic [1:0] dirty;
    wire [1:0] writes = accept ? (frame ? 2'b01 : 2'b10) : 2'b00;
    wire reuse = saved && saved_row==line && !dirty[saved_bank] && !writes[saved_bank];
    wire pop = ddram_we && !ddram_busy;
    wire prefetch = put!=take && (!front_valid || pop);
    wire drained = put==take && !front_valid && !update;
    // Keep preceding writes ordered. A continuous fill of the other
    // bank must not postpone scanout indefinitely.
    wire [8:0] next_write=take-{8'd0,front_valid};
    wire scan=pending && next_write==fence;
    always @(posedge clk) begin
        if (!reset_n) begin
            put<=0; take<=0; front_valid<=0;
        end else begin
            if (accept) begin
                fifo[put[7:0]]<=item;
                put<=put+9'd1;
            end
            if (prefetch) begin
                front<=fifo[take[7:0]];
                take<=take+9'd1;
                front_valid<=1;
            end else if (pop) front_valid<=0;
        end
    end
    // front[34] is bank, [33:18] word address, [17:16] mask.
    assign ddram_be = ddram_we ? ({6'b0,front[17:16]} << {front[19:18],1'b0}) : 8'hff;
    assign ddram_din = {4{front[15:0]}};
    always @* begin
        ddram_we=state==IDLE && front_valid && !scan;
        ddram_rd=state==REQUEST;
        ddram_addr=ddram_we ? address(front[34],front[33:20]) : read_addr;
        ddram_burstcnt=ddram_we ? 8'd1 : count;
    end

    wire [15:0] result=part(ddram_dout,lane);
    wire [14:0] to_end=15'd16384-{1'b0,result[15:2]};
    wire [7:0] initial_count = to_end < {7'b0,LENGTH} ? to_end[7:0] : LENGTH;
    logic [63:0] cache [0:511];
    logic [63:0] q;
    logic [1:0] q_lane;
    // The line pointer is already registered for each bank. On a
    // late FS change, the new pointer must be available immediately.
    // Only the cache data and its subword selector need a read cycle.
    assign display_q=pointer ? first : part(q,q_lane);
    wire [13:0] index=display_addr[15:2]-first[15:2];
    always @(posedge clk) begin
        if (state==RESPONSE && source==LINE && ddram_dout_ready)
            cache[{fill_page ^ ahead,bank,dest}]<=ddram_dout;
        q<=cache[{page,frame,index[6:0]}];
        q_lane<=display_addr[1:0];
    end

    // A read starts after earlier writes have entered the shell. Its
    // per-line dependency tracking also orders physical write responses.
    always @(posedge clk) begin
        if (!reset_n) begin
            state<=IDLE; pending<=0; ready<=0; underrun<=0; fence<=0;
            page<=0; fill_page<=0; ahead<=0; saved<=0; saved_bank<=0;
            dirty<=0; saved_row<=0; saved_descriptor<=0;
            draw_valid<=0; source<=TABLE; descriptor0<=0; descriptor1<=0;
            bank<=0; second<=0; row<=0;
            read_addr<=0; count<=0; remaining<=0; dest<=0;
            lane<=0; draw_q<=0;
        end else begin
            if (start_line) begin
                if (pending) underrun<=1;
                pending<=1;
                fence<=put+{8'd0,accept};
                row<=line;
                page<=!page;
                dirty<=0;
                saved<=0;
                ready<=reuse ? (saved_bank ? 2'b10 : 2'b01) : 2'b00;
                if (reuse) begin
                    if (saved_bank) descriptor1<=saved_descriptor;
                    else descriptor0<=saved_descriptor;
                end
            end else dirty<=dirty | writes;
            if (sample && (!line_ready || pointer || row!=line || index>14'd80)) underrun<=1;
            draw_valid<=0;
            case (state)
                IDLE: if (!start_line) begin
                    if (scan) begin
                        fill_page<=page;
                        second<=|ready;
                        pending<=0;
                        request_table(|ready ? !saved_bank : frame,row);
                    end else if (drained && !pending && draw_rd && !draw_valid) begin
                        state<=REQUEST;
                        source<=CPU;
                        read_addr<=address(!frame,draw_addr[15:2]);
                        lane<=draw_addr[1:0];
                        count<=8'd1;
                    end
                end
                REQUEST: if (!ddram_busy) begin
                    remaining<=count;
                    state<=RESPONSE;
                end
                RESPONSE: if (ddram_dout_ready) begin
                    case (source)
                        TABLE: begin
                            if (ahead) saved_descriptor<=result;
                            else if (bank) descriptor1<=result;
                            else descriptor0<=result;
                            dest<=0;
                            count<=initial_count;
                            read_addr<=address(bank,result[15:2]);
                            source<=LINE;
                            state<=REQUEST;
                        end
                        LINE: begin
                            remaining<=remaining-8'd1;
                            dest<=dest+7'd1;
                            if (remaining==1) begin
                                if (dest==7'd80) begin
                                    if (ahead) begin
                                        saved<=!start_line && !pending;
                                        saved_bank<=bank;
                                        ahead<=0;
                                        state<=IDLE;
                                    end else if (start_line || pending) begin
                                        // A very late return still belongs to the old
                                        // page. Finish the burst but never publish it.
                                        state<=IDLE;
                                    end else begin
                                        ready[bank]<=1;
                                        if (!second) begin
                                            second<=1;
                                            request_table(!bank,row);
                                        end else begin
                                            ahead<=1;
                                            saved_row<=following;
                                            request_table(frame,following);
                                        end
                                    end
                                end else begin
                                    count<=8'd80-{1'b0,dest};
                                    read_addr<=address(bank,14'd0);
                                    state<=REQUEST;
                                end
                            end
                        end
                        CPU: begin
                            if (draw_rd) begin
                                draw_valid<=1;
                                draw_q<=result;
                            end
                            state<=IDLE;
                        end
                        default: underrun<=1;
                    endcase
                end
                default: underrun<=1;
            endcase
        end
    end
endmodule
