// SPDX-License-Identifier: GPL-3.0-or-later
// Fair, non-preemptive arbitration of the three processors. Each grant
// covers the complete operand, including both halves of a longword.
module tower_bus (
    input  wire clk, reset, sh_reset, fm, rom_reserved,
    input  wire [1:0] bank,
    input  wire md_valid, md_wr,
    input  wire [23:1] md_addr,
    input  wire [1:0] md_lanes,
    input  wire [15:0] md_wdata,
    output reg md_ready,
    output reg [15:0] md_rdata,
    input  wire [1:0] sh_valid, sh_wr, sh_locked,
    input  wire [28:1] addr0, addr1,
    input  wire [3:0] lanes0, lanes1,
    input  wire [31:0] data0, data1,
    output reg [1:0] sh_ready,
    output reg [31:0] sh_rdata,
    output reg valid, wr,
    output wire console, secondary,
    output reg [28:1] addr,
    output wire [1:0] lanes,
    output wire [15:0] wdata,
    input  wire ready,
    input  wire [15:0] rdata
);
    localparam [1:0] PRIMARY = 0, SECONDARY = 1, MD = 2, NONE = 3;
    reg [1:0] owner, turn, grant;
    reg atomic_pair, double_word, lock_word;
    reg [3:0] byte_en;
    reg [31:0] write_data;
    assign console = owner == MD;
    assign secondary = owner == SECONDARY;
    assign wdata = addr[1] ? write_data[15:0] : write_data[31:16];
    assign lanes = addr[1] ? byte_en[1:0] : byte_en[3:2];

    // Map 68000 windows onto the expansion's address space. The console
    // identification and vector windows are below all external SH requests.
    function automatic [28:1] translate(input [23:1] a, input [1:0] page);
        if (a[23:2] == 22'h284c3b) translate = {27'h0000ffb, a[1]}; // MARS ID
        else if (a[23:7] == 17'h142a2) translate = {22'h000080, a[6:1]};
        else if (a[23:7] == 17'h142a3) translate = {22'h000082, a[6:1]};
        else if (a[23:9] == 15'h50a9) translate = {20'h00021, a[8:1]};
        else if (a[23:18] == 6'h21) translate = {11'h100, a[17:1]};
        else if (a[23:19] == 5'h11) translate = {10'h040, a[18:1]};
        else if (a[23:20] == 4'h9) translate = {7'h08, page, a[19:1]};
        else translate = {5'b0, a};
    endfunction
    function automatic eligible(input [28:8] a, input video_access, input reserved);
        reg video, rom;
        begin
            video = a[28:18] == 11'h100 || a[28:8] == 21'h41 || a[28:9] == 20'h21;
            rom = a[28:22] == 7'h08;
            eligible = (!video || video_access) && (!rom || !reserved);
        end
    endfunction
    wire m = md_valid && !md_ready;
    wire a = !sh_reset && sh_valid[0] && !sh_ready[0] && eligible(addr0[28:8], fm, rom_reserved);
    wire b = !sh_reset && sh_valid[1] && !sh_ready[1] && eligible(addr1[28:8], fm, rom_reserved);
    always @* begin
        if (atomic_pair && !sh_reset) grant = sh_valid[owner[0]] && !sh_ready[owner[0]] ? owner : NONE;
        else case (turn)
            PRIMARY: grant = a ? PRIMARY : b ? SECONDARY : m ? MD : NONE;
            SECONDARY: grant = b ? SECONDARY : m ? MD : a ? PRIMARY : NONE;
            default: grant = m ? MD : a ? PRIMARY : b ? SECONDARY : NONE;
        endcase
    end
    wire [28:1] cpu_addr = grant == SECONDARY ? addr1 : addr0;
    wire [3:0] cpu_mask = grant == SECONDARY ? lanes1 : lanes0;
    always @(posedge clk) begin
        sh_ready <= 0;
        if (!md_valid) md_ready <= 0;
        if (reset) begin
            valid <= 0;
            md_ready <= 0;
            turn <= PRIMARY;
            owner <= NONE;
            atomic_pair <= 0;
            lock_word <= 0;
            double_word <= 0;
        end else if (!valid) begin
            if (sh_reset) atomic_pair <= 0;
            if (grant != NONE) begin
                valid <= 1;
                owner <= grant;
                if (grant == MD) begin
                    addr <= translate(md_addr, bank);
                    wr <= md_wr;
                    write_data <= {2{md_wdata}};
                    byte_en <= {2{md_lanes}};
                    double_word <= 0;
                    lock_word <= 0;
                end else begin
                    addr <= cpu_addr[28:1];
                    wr <= sh_wr[grant[0]];
                    write_data <= grant == SECONDARY ? data1 : data0;
                    byte_en <= cpu_mask;
                    double_word <= &cpu_mask;
                    lock_word <= sh_locked[grant[0]];
                end
            end
        end else if (ready) begin
            if (!addr[1]) sh_rdata[31:16] <= rdata;
            else sh_rdata[15:0] <= rdata;
            if (double_word) begin
                double_word <= 0;
                addr[1] <= 1;
            end else begin
                valid <= 0;
                atomic_pair <= lock_word && !wr;
                turn <= console ? PRIMARY : secondary ? MD : SECONDARY;
                if (console) begin
                    md_ready <= 1;
                    md_rdata <= rdata;
                end else sh_ready[owner[0]] <= 1;
            end
        end
    end
endmodule
