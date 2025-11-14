`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 11/15/2024 03:53:59 PM
// Design Name: 
// Module Name: packet_parser_logistic
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module packet_parser_logistic
#(UNIT_SIZE  = 32) //int32
(
    input wire clk,
    input wire rst,
    input wire [512 + 32:0] rx_TDATA,
    input wire rx_TVALID,
    output wire rx_TREADY,
    output wire [31 + 1: 0] tx_TDATA,
    output wire tx_TVALID,
    input wire tx_TREADY,
    output reg [31:0] metadata,
    output reg metadata_tvalid
    );
    
    // Shift register and control for parsing 16x 32-bit words per 512-bit line
    reg [511:0] rx_payload_shift = 0;
    reg [UNIT_SIZE/8:0] words_remaining = 0; // 0..16
    reg line_tlast_reg = 0; // rx_TDATA[512] captured with the line
    reg [31 + 1:0]current_data_TDATA; //tlast + data
    reg current_data_TVALID;
    reg rx_TREADY_reg = 1;
    
    assign rx_TREADY = rx_TREADY_reg;
 
   //0ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff
    //Parse the new dataline and put each data in FIFO
    always @(posedge clk) begin
        if (words_remaining != 0) begin
            current_data_TDATA = {(line_tlast_reg && (words_remaining == 5'd1)), rx_payload_shift[31:0]};
            rx_payload_shift = {32'b0, rx_payload_shift[511:32]};
            current_data_TVALID = 1'b1;
            rx_TREADY_reg = 0;
            words_remaining = words_remaining - 5'd1;
        end

        else begin
            current_data_TVALID = 1'b0;
            if (rx_TDATA[447:0]!= 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) begin //not the configuration line
                if(rx_TVALID == 1 && rx_TREADY_reg == 1) begin  
                    rx_payload_shift = rx_TDATA[511:0];
                    line_tlast_reg = rx_TDATA[512];
                    words_remaining = 5'd16;
                    rx_TREADY_reg = 0;
                end
                else begin
                    rx_TREADY_reg = 1;
                end
            end
            else begin
                rx_TREADY_reg = 1;
            end
        end
    end
   
    reg [15:0] meta_count = 0;   
    always @(posedge clk) begin
        metadata_tvalid <= rx_TVALID & rx_TREADY & rx_TDATA[512];
        if(rx_TVALID && rx_TREADY) begin
            if (rx_TDATA[447:0]!= 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) begin
                meta_count = meta_count + 16'd64;
            end
            
            if (rx_TDATA[512] == 1'b1) begin
                metadata = {meta_count, rx_TDATA[512+16: 513]};
                meta_count = 0;
            end
        end
    end

    nukv_fifogen #(
        .DATA_SIZE(32 + 1),
        .ADDR_BITS(8)
    ) payload_fifo_inst(
        .clk(clk),
        .s_axis_tvalid(current_data_TVALID),
        .s_axis_tready(),
        .s_axis_tdata(current_data_TDATA),
        .m_axis_tvalid(tx_TVALID),
        .m_axis_tready(tx_TREADY),
        .m_axis_tdata(tx_TDATA)
    );
                
endmodule
