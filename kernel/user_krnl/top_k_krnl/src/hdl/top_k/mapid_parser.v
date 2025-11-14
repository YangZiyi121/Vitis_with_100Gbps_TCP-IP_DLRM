`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 09/13/2025 06:49:10 PM
// Design Name: 
// Module Name: sparse_tensor_parser
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
//   Parses 513-bit AXI-style payload lines (tlast + 512-bit data) with 32-bit metadata
//   into a stream of 32-bit words, emitting 16 words per 512-bit line and
//   propagating tlast on the final word. Skips configuration lines consisting of
//   all-ones payload as in existing packet parsers.
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module mapid_parser
#(UNIT_SIZE  = 32)
(
    input  wire clk,
    input  wire [512 + 32:0] rx_TDATA, // {meta[31:0], tlast, payload[511:0]}
    input  wire rx_TVALID,
    output wire rx_TREADY,
    output wire [64:0] tx_TDATA,  // {tlast, data1[31:0], data0[31:0]}
    output wire tx_TVALID,
    input  wire tx_TREADY,
    output reg  [31:0] metadata,
    output reg  metadata_tvalid
);
    // Shift register and control for parsing 16x 32-bit words per 512-bit line
    reg [511:0] rx_payload_shift = 0;
    reg [UNIT_SIZE/2:0] words_remaining = 0; // up to 16
    reg line_tlast_reg = 0; // rx_TDATA[512] captured with the line
    reg [64:0] current_data_TDATA; // {tlast, data1, data0}
    reg current_data_TVALID = 0;
    reg rx_TREADY_reg = 1;

    assign rx_TREADY = rx_TREADY_reg;

    // Output FIFO to decouple parser from downstream backpressure (65-bit)
    nukv_fifogen #(
        .DATA_SIZE(65),
        .ADDR_BITS(10)
    ) mapid_parser_out_fifo (
        .clk(clk),
        .rst(0),
        .s_axis_tvalid(current_data_TVALID),
        .s_axis_tready(),
        .s_axis_tdata(current_data_TDATA),
        .m_axis_tvalid(tx_TVALID),
        .m_axis_tready(tx_TREADY),
        .m_axis_tdata(tx_TDATA)
    );

    always @(posedge clk) begin
        if (words_remaining != 0) begin
            // Emit two 32-bit words per cycle; tlast asserted on final pair
            current_data_TDATA <= { (line_tlast_reg && (words_remaining == 5'd2)), rx_payload_shift[63:32], rx_payload_shift[31:0] };
            rx_payload_shift <= {64'b0, rx_payload_shift[511:64]};
            current_data_TVALID <= 1'b1;
            rx_TREADY_reg <= 0;
            words_remaining <= words_remaining - 5'd2;
        end else begin
            current_data_TVALID <= 1'b0;
            // Skip configuration line (all ones) similar to logistic parser
            if (rx_TDATA[447:0] != 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) begin
                if (rx_TVALID == 1 && rx_TREADY_reg == 1) begin
                    rx_payload_shift <= rx_TDATA[511:0];
                    line_tlast_reg <= rx_TDATA[512];
                    words_remaining <= 5'd16;
                    rx_TREADY_reg <= 0;
                end else begin
                    rx_TREADY_reg <= 1;
                end
            end else begin
                rx_TREADY_reg <= 1;
            end
        end
    end

    // Metadata: emit once per frame end (tlast of line)
    reg [15:0] meta_count = 0; 
    reg need_config = 0;  
    always @(posedge clk) begin
        metadata_tvalid <= rx_TVALID & rx_TREADY & rx_TDATA[512] & (rx_TDATA[447:0] != 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF);
        if (rx_TVALID && rx_TREADY) begin
            if (rx_TDATA[447:0] == 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) begin
                if (rx_TDATA[503:500] != 4'hf) begin
                    need_config = 1;
                end else begin
                    need_config = 0;
                end
            end
            if (rx_TDATA[447:0] != 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) begin
                meta_count <= meta_count + 16'd64;
            end
            if (rx_TDATA[512] == 1'b1) begin
                if (need_config) begin
                    metadata <= {meta_count + 16'd128, rx_TDATA[512+16: 513]};
                end else begin
                    metadata <= {meta_count + 16'd64, rx_TDATA[512+16: 513]};
                end
                meta_count <= 0;
            end
        end
    end

endmodule