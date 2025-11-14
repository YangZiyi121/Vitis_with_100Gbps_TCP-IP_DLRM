`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 09/17/2025 
// Design Name: 
// Module Name: spare_parser
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: Parser for sparse tensor conversion - extracts the core parsing logic
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////

module spare_parser
#(parameter FEATURE_NUMBER = 26, UNIT_SIZE = 32)
(
    input wire clk,
    input wire [512+32:0] rx_TDATA,  // {meta[31:0], tlast, payload[511:0]}
    input wire rx_TVALID,
    output wire rx_TREADY,
    output wire [32:0] tx_TDATA,     // {tlast, data[31:0]}
    output wire tx_TVALID,
    input wire tx_TREADY,
    output wire [15:0] tx_session_id, // current active metadata[15:0] (session id)
    output wire tx_session_id_tvalid  // 1-cycle pulse when tx_TDATA.tlast transfers
);

    // Shift register and control for parsing 16x 32-bit words per 512-bit line
    reg [511:0] rx_payload_shift = 0;
    reg [UNIT_SIZE/2:0] words_remaining = 0; // up to 16
    reg line_tlast_reg = 0; // rx_TDATA[512] captured with the line
    reg [32:0] current_data_TDATA; // {tlast, data[31:0]}
    reg current_data_TVALID = 0;
    reg rx_TREADY_reg = 1;
    reg [15:0] session_id_reg = 16'b0; // latched from metadata[15:0] per input line

    assign rx_TREADY = rx_TREADY_reg;
    // Simple output FIFO to buffer parsed data; output when tx_TREADY is 1
    wire [32:0] out_fifo_m_tdata;
    wire out_fifo_m_tvalid;

    assign tx_TDATA  = out_fifo_m_tdata;
    assign tx_TVALID = out_fifo_m_tvalid;
    assign tx_session_id = rx_TDATA[528:513];
    assign tx_session_id_tvalid = rx_TDATA[512] && rx_TVALID && rx_TREADY;

    axis_data_fifo_32_long spare_parser_out_fifo(
        .s_axis_aresetn(1'b1),
        .s_axis_aclk(clk),
        .s_axis_tvalid(current_data_TVALID),
        .s_axis_tready(),
        .s_axis_tdata(current_data_TDATA),
        .m_axis_tvalid(out_fifo_m_tvalid),
        .m_axis_tready(tx_TREADY),
        .m_axis_tdata(out_fifo_m_tdata)
    );

    always @(posedge clk) begin
        if (words_remaining != 0) begin
            // Output current word with tlast only on the last word of the last line
            current_data_TDATA <= {(line_tlast_reg && (words_remaining == 5'd1)), rx_payload_shift[31:0]};
            rx_payload_shift <= {32'b0, rx_payload_shift[511:32]};
            current_data_TVALID <= 1'b1;
            rx_TREADY_reg <= 0;
            words_remaining <= words_remaining - 5'd1;
        end else begin
            current_data_TVALID <= 1'b0;
            // Skip configuration line (all ones) similar to mapid parser
            // a = {WIDTH{448'hf}};
            if (rx_TDATA[447:0] != 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) begin
                if (rx_TVALID == 1 && rx_TREADY_reg == 1) begin
                    rx_payload_shift <= rx_TDATA[511:0];
                    line_tlast_reg <= rx_TDATA[512];
                    words_remaining <= 5'd16;
                    rx_TREADY_reg <= 0;
                    // Latch session id from metadata[15:0]
                    session_id_reg <= rx_TDATA[528:513]; // rx_TDATA[544:513] is metadata[31:0], take [15:0]
                end else begin
                    rx_TREADY_reg <= 1;
                end
            end else begin
                rx_TREADY_reg <= 1;
            end
        end
    end

endmodule 