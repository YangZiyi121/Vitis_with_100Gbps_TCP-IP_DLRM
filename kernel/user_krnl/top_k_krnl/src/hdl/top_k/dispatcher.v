`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 21.07.2023 14:30:04
// Design Name: 
// Module Name: dispatcher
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
module dispatcher 
#(ECHO  = 16'b0000, TOP_K = 16'b0001, MM = 16'b0010, LOG = 6'b0011, CRYPTO=16'b0100 , NORM=16'b0101)
(
    input wire clk,
    input wire [512 + 88 : 0] rx_TDATA,
    input wire rx_TVALID,
    output wire rx_TREADY,
    //output wire [512 + 88 + 16 + 16:0] tx_TDATA, //{packet_size, workload_selection,  session_ID, rx_TDATA}
    output wire [512 + 32 + 32 + 16:0] tx_TDATA, //{packet_size, workload_selection,  session_ID, rx_TDATA}
    output wire tx_TVALID,
    input wire tx_TREADY
    );
    
    reg [15:0] workload_selection;
    reg [512 + 88 + 32 + 16:0] rx_TDATA_combined; //{tx_selection, rx_TDATA}
    reg rx_TVALID_combined;
    reg [31:0] packet_size;
    reg [31:0] meta_data;
    
    //assign rx_TREADY=1;
    //dataline counter, recognize new configuration line
    always @(posedge clk) begin
        rx_TVALID_combined = rx_TVALID; 
        //This line is configuration line,
        if (rx_TVALID == 1 && rx_TREADY == 1 && rx_TDATA[447:0] == 448'hffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff) begin
             workload_selection = rx_TDATA[511: 496];
             packet_size =  rx_TDATA[479: 448];   //32-bit 
             rx_TDATA_combined = {packet_size, workload_selection , rx_TDATA[512+32: 0]};     
             meta_data = rx_TDATA[512+32: 513];
        end
        //This line is normal line 
        else if (rx_TVALID == 1 && rx_TREADY == 1) begin
             rx_TDATA_combined = {packet_size, workload_selection, rx_TDATA[512+32: 0]};  
             meta_data = rx_TDATA[512+32: 513];
        end
    end
    
   //Send data to FIFO 
//    nukv_fifogen #(
//            .DATA_SIZE(512 + 88 + 1 + 16 + 16), //with TLAST encrypted in TDATA, clear signal 
//            //{packet_size, tx_selection, rx_TDATA}
//            .ADDR_BITS(12)
//        ) fifo_inst (
//                .clk(clk),
//                .s_axis_tvalid(rx_TVALID_combined && rx_TREADY),
//                .s_axis_tready(),
//                .s_axis_tdata(rx_TDATA_combined),  
//                .m_axis_tvalid(tx_TVALID),
//                .m_axis_tready(tx_TREADY),
//                .m_axis_tdata(tx_TDATA)
//        ); 

wire [599:0] tx_TDATA_reg;
axis_data_fifo_2 fifo_inst(
  .s_axis_aresetn(1'b1),  // input wire s_axis_aresetn
  .s_axis_aclk(clk),        // input wire s_axis_aclk
  .s_axis_tvalid(rx_TVALID_combined),    // input wire s_axis_tvalid
  .s_axis_tready(rx_TREADY),    // output wire s_axis_tready
  .s_axis_tdata({7'b0, rx_TDATA_combined}),      // input wire [639 : 0] s_axis_tdata
  .m_axis_tvalid(tx_TVALID),    // output wire m_axis_tvalid
  .m_axis_tready(tx_TREADY),    // input wire m_axis_tready
  .m_axis_tdata(tx_TDATA_reg)      // output wire [639 : 0] m_axis_tdata
);
assign tx_TDATA = tx_TDATA_reg[592:0];
       	
endmodule