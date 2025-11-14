`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 10/11/2024 05:41:48 PM
// Design Name: 
// Module Name: Logistic_workload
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
module Logistic_workload //This functions has item-level granularity
#(ECHO  = 16'b0000, TOP_K = 16'b0001, MM = 16'b0010, LOG=16'b0011)
(
    input wire clk,
    input wire [512:0] rx_TDATA,
    input wire rx_TVALID,
    output wire rx_TREADY,
    input wire [31:0] meta_TDATA,
    input wire [15:0] workload_selection, 
    output reg [511+1:0] pkt_tx_TDATA_payload,
    output reg tx_data_TVALID,
    input  wire tx_data_TREADY,
    output wire [31:0] meta_TDATA_out, 
    output wire meta_TVALID_out
);
    

    
    reg rx_TVALID_int;
    // Selection logic
    always @* begin
       if(workload_selection[3:0] == LOG) begin
           rx_TVALID_int = rx_TVALID;
       end else begin
           rx_TVALID_int = 0;
       end
    end
            
    
    wire FIFO_output_TVALID;
    wire FIFO_output_TREADY_int;
    wire [512+32:0] FIFO_output_TDATA;
    
    nukv_fifogen #(
        .DATA_SIZE(513+32), // tlast + tdata
        .ADDR_BITS(10)
    ) fifo_inst (
        .clk(clk),
        .rst(0),
        .s_axis_tvalid(rx_TVALID_int),
        .s_axis_tready(rx_TREADY),
        .s_axis_tdata({meta_TDATA, rx_TDATA}),
        .m_axis_tvalid(FIFO_output_TVALID),
        .m_axis_tready(FIFO_output_TREADY_int),
        .m_axis_tdata(FIFO_output_TDATA)
    );
    
    
    wire [31 + 1:0] parsed_pkt_tx_TDATA;
    wire pkt_tx_TVALID_int;
    wire [31:0] meta_tdata_input;
    wire metadata_tvalid;
    
    packet_parser_logistic packet_parser_logistic_inst(
        .clk(clk),
        .rx_TDATA(FIFO_output_TDATA),
        .rx_TVALID(FIFO_output_TVALID),
        .rx_TREADY(FIFO_output_TREADY_int),
        .tx_TDATA(parsed_pkt_tx_TDATA),
        .tx_TVALID(pkt_tx_TVALID_int),
        .tx_TREADY(input_sub_ready),
        .metadata(meta_tdata_input),
        .metadata_tvalid(metadata_tvalid)
 
    );
    
    nukv_fifogen #(
        .DATA_SIZE(32),
        .ADDR_BITS(10)
    ) metadata_inst(
        .clk(clk),
        .s_axis_tvalid(metadata_tvalid),
        .s_axis_tready(),
        //.s_axis_tdata({meta_TDATA_calculated, meta_TDATA[15:0]}),
        .s_axis_tdata(meta_tdata_input),
        .m_axis_tvalid(meta_TVALID_out),
        .m_axis_tready(tx_data_TVALID && pkt_tx_TDATA_payload[512]),
        .m_axis_tdata(meta_TDATA_out)
    ); 
    
    wire m_axis_result_tvalid_sub;
    wire m_axis_result_tready_sub;
    wire m_axis_result_tlast_sub;
    wire input_sub_ready;
    wire [31:0] m_axis_result_tdata_sub;
    
    floating_point_0 substraction_inst (
      .aclk(clk),                                  // input wire aclk
      .s_axis_a_tvalid(pkt_tx_TVALID_int),            // input wire s_axis_a_tvalid
      .s_axis_a_tready(),            // output wire s_axis_a_tready
      .s_axis_a_tdata(32'h3F800000),              // input wire [31 : 0] s_axis_a_tdata
      .s_axis_b_tvalid(pkt_tx_TVALID_int),            // input wire s_axis_b_tvalid
      .s_axis_b_tready(input_sub_ready),            // output wire s_axis_b_tready
      .s_axis_b_tdata(parsed_pkt_tx_TDATA[31:0]),              // input wire [31 : 0] s_axis_b_tdata
      .s_axis_b_tlast(parsed_pkt_tx_TDATA[32]),              // input wire s_axis_b_tlast
      .m_axis_result_tvalid(m_axis_result_tvalid_sub),  // output wire m_axis_result_tvalid
      .m_axis_result_tready(m_axis_result_tready_sub),  // input wire m_axis_result_tready
      .m_axis_result_tdata(m_axis_result_tdata_sub),    // output wire [31 : 0] m_axis_result_tdata
      .m_axis_result_tlast(m_axis_result_tlast_sub)    // output wire m_axis_result_tlast
    );
    
    wire m_axis_result_tvalid_sub_up;
    wire [31:0] m_axis_result_tdata_sub_up;
       nukv_fifogen #(
        .DATA_SIZE(32),
        .ADDR_BITS(8)
    ) middle_result_fifo_inst(
        .clk(clk),
        .s_axis_tvalid(pkt_tx_TVALID_int),
        .s_axis_tready(),
        .s_axis_tdata(parsed_pkt_tx_TDATA),
        .m_axis_tvalid(m_axis_result_tvalid_sub_up),
        .m_axis_tready(m_axis_result_tvalid_sub && m_axis_result_tready_sub),
        .m_axis_tdata(m_axis_result_tdata_sub_up)
    );
    
    wire m_axis_result_tvalid_div;
    wire m_axis_result_tready_div;
    wire m_axis_result_tlast_div;
    wire [31:0] m_axis_result_tdata_div;
    
    floating_point_1 divider_inst (
      .aclk(clk),                                  // input wire aclk
      .s_axis_a_tvalid(m_axis_result_tvalid_sub_up && m_axis_result_tvalid_sub && m_axis_result_tready_sub),            // input wire s_axis_a_tvalid
      .s_axis_a_tready(),            // output wire s_axis_a_tready
      .s_axis_a_tdata(m_axis_result_tdata_sub_up),              // input wire [31 : 0] s_axis_a_tdata
      .s_axis_b_tvalid(m_axis_result_tvalid_sub),            // input wire s_axis_b_tvalid
      .s_axis_b_tready(m_axis_result_tready_sub),            // output wire s_axis_b_tready
      .s_axis_b_tdata(m_axis_result_tdata_sub),              // input wire [31 : 0] s_axis_b_tdata
      .s_axis_b_tlast(m_axis_result_tlast_sub),              // input wire s_axis_b_tlast
      .m_axis_result_tvalid(m_axis_result_tvalid_div),  // output wire m_axis_result_tvalid
      .m_axis_result_tready(m_axis_result_tready_div),  // input wire m_axis_result_tready
      .m_axis_result_tdata(m_axis_result_tdata_div),    // output wire [31 : 0] m_axis_result_tdata
      .m_axis_result_tlast(m_axis_result_tlast_div)    // output wire m_axis_result_tlast
    );
     
    wire m_axis_result_tvalid_log;
    wire m_axis_result_tlast_log;
    wire [31:0] m_axis_result_tdata_log;  
     
   floating_point_2 log_inst (
      .aclk(clk),                                  // input wire aclk
      .s_axis_a_tvalid(m_axis_result_tvalid_div),            // input wire s_axis_a_tvalid
      .s_axis_a_tready(m_axis_result_tready_div),            // output wire s_axis_a_tready
      .s_axis_a_tdata(m_axis_result_tdata_div),              // input wire [31 : 0] s_axis_a_tdata
      .s_axis_a_tlast(m_axis_result_tlast_div),              // input wire s_axis_a_tlast
      .m_axis_result_tvalid(m_axis_result_tvalid_log),  // output wire m_axis_result_tvalid
      .m_axis_result_tready(1'b1),  // input wire m_axis_result_tready
      .m_axis_result_tdata(m_axis_result_tdata_log),    // output wire [31 : 0] m_axis_result_tdata
      .m_axis_result_tlast(m_axis_result_tlast_log)    // output wire m_axis_result_tlast
);
    
    wire [32:0] output_payload;
    wire output_tvalid;
    wire output_tready;
    
    nukv_fifogen #(
        .DATA_SIZE(32 + 1),
        .ADDR_BITS(8)
    ) payload_fifo_inst(
        .clk(clk),
        .s_axis_tvalid(m_axis_result_tvalid_log),
        .s_axis_tready(),
        .s_axis_tdata({m_axis_result_tlast_log, m_axis_result_tdata_log}),
        .m_axis_tvalid(output_tvalid),
        .m_axis_tready(output_tready),
        .m_axis_tdata(output_payload)
    );
    
    
    assign output_tready = (meta_TVALID_out == 1'b1)? 1: 0;
        
    //reg [512:0] pkt_tx_TDATA_payload_reg = 0;
    reg [16:0] count=0;
    always @(posedge clk) begin
        if(output_tready && output_tvalid) begin
            if(count == 15) begin
                pkt_tx_TDATA_payload = pkt_tx_TDATA_payload << 32;
                pkt_tx_TDATA_payload[511:0] = {pkt_tx_TDATA_payload[511:32], output_payload[31:0]};
                tx_data_TVALID = 1'b1;
                count = 0;
            end
            else if (count < 15) begin
                pkt_tx_TDATA_payload = pkt_tx_TDATA_payload << 32;
                pkt_tx_TDATA_payload[511:0] = {pkt_tx_TDATA_payload[511:32], output_payload[31:0]};
                tx_data_TVALID = 1'b0;
                count = count + 1;
            end
            //last dataline
            if (output_payload[32] == 1'b1) begin
                pkt_tx_TDATA_payload[512] = 1'b1;
                //tx_data_TVALID = 1'b1;
            end
            else begin
                pkt_tx_TDATA_payload[512] = 1'b0;
                //tx_data_TVALID = 1'b0;
            end
        end
        else begin
               tx_data_TVALID = 1'b0;
        end
    end
    
    
    
endmodule