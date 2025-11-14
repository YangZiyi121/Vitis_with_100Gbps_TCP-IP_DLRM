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


module packet_parser_normalization
(
    input wire clk,
    input wire rst,
    input wire [512 + 32:0] rx_TDATA,
    input wire rx_TVALID,
    output wire rx_TREADY,
    output wire [31 + 1: 0] tx_TDATA,
    output wire tx_TVALID,
    input wire tx_TREADY,
    output wire [31 + 1: 0] tx_TDATA_final,
    output wire tx_TVALID_final,
    input wire tx_TREADY_final,
    output reg [31:0] metadata,
    output reg metadata_tvalid
    );
    
    reg [511+1:0] rx_TDATA_parsing = 0;
    reg [31 + 1:0]current_data_TDATA; //tlast + data
    reg current_data_TVALID;
    reg rx_TREADY_reg = 1;
    
    assign rx_TREADY = rx_TREADY_reg;
 
   //0ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff
    //Parse the new dataline and put each data in FIFO
    always @(posedge clk) begin
        if(rx_TDATA_parsing != 0) begin      //parsing the current
            if((rx_TDATA_parsing[511 + 1: 31 + 1 + 1] == 0) && (rx_TDATA_parsing[31+1] == 1'b1)) begin    //is the last
                current_data_TDATA = {1'b1, rx_TDATA_parsing[31:0]};   
                rx_TDATA_parsing = 0; //shift
                current_data_TVALID = 1'b1; 
                rx_TREADY_reg = 0;
            end
            else begin      //not the last of this dataline
                current_data_TDATA = {1'b0, rx_TDATA_parsing[31:0]};  //not the last
                rx_TDATA_parsing = {32'b0, rx_TDATA_parsing[511 + 1: 31+1]}; //shift
                current_data_TVALID = 1'b1; 
                rx_TREADY_reg = 0;
            end    
        end

        else begin
            current_data_TVALID = 1'b0;
            if (rx_TDATA[447:0]!= 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) begin //not the configuration line
                if(rx_TVALID == 1 && rx_TREADY_reg == 1) begin  
                    rx_TDATA_parsing = rx_TDATA[512:0];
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
    
    
    
   //Send data to FIFO 
//    nukv_fifogen #(
//            .DATA_SIZE(32 + 1), //with TLAST encrypted in TDATA, clear signal
//            .ADDR_BITS(10)
//        ) fifo_inst (
//                .clk(clk),
//                .rst(rst),
//                .s_axis_tvalid(current_data_TVALID),
//                .s_axis_tready(),
//                .s_axis_tdata(current_data_TDATA),  
//                .m_axis_tvalid(tx_TVALID),
//                .m_axis_tready(tx_TREADY),
//                .m_axis_tdata(tx_TDATA)
//                ); 	
    axis_data_fifo_32_long fifo_inst (
      .s_axis_aresetn(1'b1),  // input wire s_axis_aresetn
      .s_axis_aclk(clk),        // input wire s_axis_aclk
      .s_axis_tvalid(current_data_TVALID),    // input wire s_axis_tvalid
      .s_axis_tready(),    // output wire s_axis_tready
      .s_axis_tdata(current_data_TDATA),      // input wire [63 : 0] s_axis_tdata
      .m_axis_tvalid(tx_TVALID),    // output wire m_axis_tvalid
      .m_axis_tready(tx_TREADY),    // input wire m_axis_tready
      .m_axis_tdata(tx_TDATA)      // output wire [63 : 0] m_axis_tdata
    );
    
    
       //Send data to FIFO 
//    nukv_fifogen #(
//            .DATA_SIZE(32 + 1), //with TLAST encrypted in TDATA, clear signal
//            .ADDR_BITS(10)
//        ) fifo_final_inst (
//                .clk(clk),
//                .rst(rst),
//                .s_axis_tvalid(current_data_TVALID),
//                .s_axis_tready(),
//                .s_axis_tdata(current_data_TDATA),  
//                .m_axis_tvalid(tx_TVALID_final),
//                .m_axis_tready(tx_TREADY_final),
//                .m_axis_tdata(tx_TDATA_final)
//                ); 	
     axis_data_fifo_32_long fifo_final_inst(
      .s_axis_aresetn(1'b1),  // input wire s_axis_aresetn
      .s_axis_aclk(clk),        // input wire s_axis_aclk
      .s_axis_tvalid(current_data_TVALID),    // input wire s_axis_tvalid
      .s_axis_tready(),    // output wire s_axis_tready
      .s_axis_tdata(current_data_TDATA),      // input wire [63 : 0] s_axis_tdata
      .m_axis_tvalid(tx_TVALID_final),    // output wire m_axis_tvalid
      .m_axis_tready(tx_TREADY_final),    // input wire m_axis_tready
      .m_axis_tdata(tx_TDATA_final)      // output wire [63 : 0] m_axis_tdata
    );   
                
endmodule
