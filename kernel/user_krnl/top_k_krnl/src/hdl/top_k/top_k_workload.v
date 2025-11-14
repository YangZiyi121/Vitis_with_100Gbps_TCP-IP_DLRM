`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 22.07.2023 14:47:28
// Design Name: 
// Module Name: top_k_workload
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


module top_k_workload
#(ECHO  = 16'b0000, TOP_K = 16'b0001, MM = 16'b0010)
(
    input wire clk,
    input wire [512:0] rx_TDATA,
    input wire rx_TVALID,
    output wire rx_TREADY,
    input wire [31:0] meta_TDATA, //session ID, getting from the TCP-IP stack
    input wire [15:0] workload_selection, //extracted from the header
    output wire [511:0] pkt_tx_TDATA_payload,
    output wire tx_data_TVALID,
    input  wire tx_data_TREADY,
    output wire [31:0] meta_TDATA_out, 
    output wire meta_TVALID_out
    );
    
    reg rx_TVALID_int;
    
    /**selection**/
    always @* begin
       if(workload_selection == TOP_K) begin
           rx_TVALID_int = rx_TVALID;
       end 
       else begin
           rx_TVALID_int = 0;
       end
    end
    
   
   wire FIFO_output_TVALID;
   wire FIFO_output_TREADY;
   wire [512+32:0] FIFO_output_TDATA;
    
//   nukv_fifogen #(
//        .DATA_SIZE(513+32), //tlast + tdata
//        .ADDR_BITS(10)
//    ) fifo_inst(
//        .clk(clk),
//        .rst(0),
//        .s_axis_tvalid(rx_TVALID_int),
//        .s_axis_tready(rx_TREADY),
//        .s_axis_tdata({meta_TDATA, rx_TDATA}),
//        .m_axis_tvalid(FIFO_output_TVALID),
//        .m_axis_tready(FIFO_output_TREADY),
//        .m_axis_tdata(FIFO_output_TDATA)
//    );
 axis_data_fifo_3 fifo_inst_intput (
  .s_axis_aresetn(1'b1),  // input wire s_axis_aresetn
  .s_axis_aclk(clk),        // input wire s_axis_aclk
  .s_axis_tvalid(rx_TVALID_int),    // input wire s_axis_tvalid
  .s_axis_tready(rx_TREADY),    // output wire s_axis_tready
  .s_axis_tdata({7'b0, meta_TDATA, rx_TDATA}),      // input wire [39 : 0] s_axis_tdata
  .m_axis_tvalid(FIFO_output_TVALID),    // output wire m_axis_tvalid
  .m_axis_tready(FIFO_output_TREADY),    // input wire m_axis_tready
  .m_axis_tdata(FIFO_output_TDATA)      // output wire [39 : 0] m_axis_tdata
);    
    
   packet_parser_top_k packet_parser_top_k_inst(
        .clk(clk),
        .rx_TDATA(FIFO_output_TDATA[512:0]),
        .rx_TVALID(FIFO_output_TVALID),
        .rx_TREADY(FIFO_output_TREADY),
        .tx_TDATA(parsed_pkt_tx_TDATA),
        .tx_TVALID(pkt_tx_TVALID_int),
        .tx_TREADY(pkt_tx_TREADY_int)
 
    );

    wire [31 + 1 + 1: 0] parsed_pkt_tx_TDATA; //clear+tlast+tdata
    //wire [15:0] enable_int; //for storing the K of top-k sorting
    wire pkt_tx_TVALID_int;
    wire pkt_tx_TREADY_int;
    


    wire meta_TVALID_out;
    

//    nukv_fifogen #(
//        .DATA_SIZE(32),
//        .ADDR_BITS(10)
//    ) metadata_inst(
//        .clk(clk),
//        .s_axis_tvalid(FIFO_output_TVALID & FIFO_output_TREADY & FIFO_output_TDATA[512]),
//        .s_axis_tready(),
//        .s_axis_tdata(FIFO_output_TDATA[512 + 32: 512 + 1]),
//        .m_axis_tvalid(meta_TVALID_out),
//        .m_axis_tready(tx_data_TVALID),
//        .m_axis_tdata(meta_TDATA_out)
//    ); 
 axis_data_fifo_40 fifo_inst_output (
  .s_axis_aresetn(1'b1),  // input wire s_axis_aresetn
  .s_axis_aclk(clk),        // input wire s_axis_aclk
  .s_axis_tvalid(FIFO_output_TVALID & FIFO_output_TREADY & FIFO_output_TDATA[512]),    // input wire s_axis_tvalid
  .s_axis_tready(),    // output wire s_axis_tready
  .s_axis_tdata(FIFO_output_TDATA[512 + 32: 512 + 1]),      // input wire [39 : 0] s_axis_tdata
  .m_axis_tvalid(meta_TVALID_out),    // output wire m_axis_tvalid
  .m_axis_tready(tx_data_TVALID),    // input wire m_axis_tready
  .m_axis_tdata(meta_TDATA_out)      // output wire [39 : 0] m_axis_tdata
);

top_k_block top_k_block_inst(
    .clk(clk),
    .rx_data_TVALID(pkt_tx_TVALID_int),
    .rx_data_TLAST(parsed_pkt_tx_TDATA[31+1] && pkt_tx_TVALID_int),  
    .clear(parsed_pkt_tx_TDATA[33]),
    .rx_data_TREADY(pkt_tx_TREADY_int),
    .rx_data_TDATA(parsed_pkt_tx_TDATA[31:0]),
    .tx_data_TVALID(tx_data_TVALID),
    .tx_data_TREADY(tx_data_TREADY),
    .tx_data_TDATA(pkt_tx_TDATA_payload)
);
 
    
endmodule