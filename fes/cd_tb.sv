// SPDX-License-Identifier: GPL-3.0-or-later
// Drive the same user-I/O transactions as the FES Mega-CD service.
module cd_tb;
    reg clk = 0, selected = 0, strobe = 0;
    always #5 clk = !clk;
    reg [15:0] din = 0;
    wire [35:0] ext;
    assign ext[35:16] = {1'b0, selected, strobe, 1'bz, din};
    reg [48:0] command = 0;
    wire [48:0] reply;
    reg audio_ready = 0;
    hps_ext drive(.clk_sys(clk), .EXT_BUS(ext), .cd_in(command), .cd_out(reply),
                  .cdda_ready(audio_ready), .cd_data_ready(1'b1));

    task automatic send(input [15:0] data, input [15:0] expected);
        begin
            selected = 1;
            din = data;
            strobe = 1;
            @(negedge clk);
            if (ext[32] !== 1 || ext[15:0] !== expected) $fatal(1,"bad reply word %h", ext[15:0]);
            strobe = 0;
            repeat (3) @(negedge clk);
        end
    endtask
    task automatic finish_transfer(input [48:0] expected);
        begin
            selected = 0;
            repeat (50) begin
                @(negedge clk);
                if (ext[32] !== 0 || reply !== expected) $fatal(1,"duplicate or missing CDD reply");
            end
        end
    endtask
    reg wr = 0;
    reg [15:0] data = 0;
    wire busy, cd_wr;
    wire [15:0] out;
    fes_cd_write fifo(.clk(clk), .wr(wr), .data(data), .busy(busy), .strobe(cd_wr), .word_out(out));
    integer word_index, n;
    initial begin
        repeat (3) @(negedge clk);
        command = {1'b1,48'h56789ABCDEF0};
        repeat (3) @(negedge clk);
        send('h34, 1); send(0, 0); send(0,'hDEF0); send(0,'h9ABC); send(0,'h5678);
        finish_transfer(0);
        send('h34, 1); send(1, 0); send(0, 0);
        finish_transfer(0);
        audio_ready = 1;
        send('h34, 1); send(1, 0); send(0, 1);
        finish_transfer(0);
        send('h35, 0); send('h1111, 0); send('h2222, 0); send('h0133, 0);
        finish_transfer({1'b1,48'h013322221111});
        send('h35, 0); send('h1111, 0); // truncated, no completion
        finish_transfer({1'b1,48'h013322221111});
        send('h35, 0); send('h5555, 0); send('h6666, 0); send('h0077, 0);
        finish_transfer({1'b0,48'h007766665555});
        // One 2352-byte raw sector with no spare clocks between words.
        for (word_index = 0; word_index < 1176; word_index = word_index + 1) begin
            if (busy) $fatal(1,"stuck wait");
            data = word_index;
            wr = 1;
            for (n = 0; n < 16; n = n + 1) begin
                @(negedge clk);
                wr = 0;
                if (cd_wr !== (n < 8) || busy !== (n < 15) || out !== data)
                    $fatal(1,"bad word %d phase %d",word_index,n);
            end
        end
        $display("PASS: CDD command, audio readiness, single reply edge, 1176 sector words");
        $finish;
    end
endmodule
