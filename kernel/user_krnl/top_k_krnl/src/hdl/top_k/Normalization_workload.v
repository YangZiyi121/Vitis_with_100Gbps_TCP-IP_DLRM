`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 11/20/2024 07:45:42 PM
// Design Name: 
// Module Name: Normalization_workload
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
module Normalization_workload
#(ECHO  = 16'b0000, TOP_K = 16'b0001, MM = 16'b0010, LOG=16'b0011, NORM=16'b0101)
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
       if(workload_selection[3:0] == NORM) begin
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
        .ADDR_BITS(9)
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
    reg input_norm_ready = 1'b1;
    wire [31:0] meta_tdata_input;
    
    wire [31+1: 0] parsed_pkt_tx_TDATA_result;
    wire pkt_tx_TVALID_int_result;
    wire input_result_ready;
    wire metadata_tvalid;
    packet_parser_normalization packet_parser_normalization_inst(
        .clk(clk),
        .rx_TDATA(FIFO_output_TDATA[512 + 32:0]),
        .rx_TVALID(FIFO_output_TVALID),
        .rx_TREADY(FIFO_output_TREADY_int),
        .tx_TDATA(parsed_pkt_tx_TDATA),
        .tx_TVALID(pkt_tx_TVALID_int),
        .tx_TREADY(input_norm_ready),
        .tx_TDATA_final(parsed_pkt_tx_TDATA_result),
        .tx_TVALID_final(pkt_tx_TVALID_int_result),
        .tx_TREADY_final(input_result_ready),
        .metadata(meta_tdata_input),
        .metadata_tvalid(metadata_tvalid)
    );
   
    nukv_fifogen #(
        .DATA_SIZE(32),
        .ADDR_BITS(9)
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

    wire m_axis_max_tvalid;
    reg m_axis_max_tready = 1'b1;
    wire m_axis_max_tlast;
    wire [7:0] m_axis_max_result_tdata;
    
    reg [32:0] s_axis_max_tdata = 32'hFF7FFFFF;
    reg s_axis_max_tvalid = 1'b1;
    
   Max_comparator max_comparator_inst (
        .aclk(clk),                                  // input wire aclk
        .s_axis_a_tvalid(pkt_tx_TVALID_int && input_norm_ready),            // input wire s_axis_a_tvalid
        .s_axis_a_tready(),            // output wire s_axis_a_tready
        .s_axis_a_tdata(parsed_pkt_tx_TDATA[31:0]),              // input wire [31 : 0] s_axis_a_tdata
        .s_axis_a_tlast(parsed_pkt_tx_TDATA[32]),              // input wire s_axis_a_tlast
        .s_axis_b_tvalid(s_axis_max_tvalid),            // input wire s_axis_b_tvalid
        .s_axis_b_tready(),            // output wire s_axis_b_tready
        .s_axis_b_tdata(s_axis_max_tdata[31:0]),              // input wire [31 : 0] s_axis_b_tdata
        .m_axis_result_tvalid(m_axis_max_tvalid),  // output wire m_axis_result_tvalid
        .m_axis_result_tready(m_axis_max_tready),  // input wire m_axis_result_tready
        .m_axis_result_tdata(m_axis_max_result_tdata),   // output wire [7 : 0] m_axis_result_tdata
        .m_axis_result_tlast(m_axis_max_tlast)    // output wire m_axis_result_tlast
    );
    
    reg [31:0] parsed_max_1,parsed_max_2, parsed_max_3;
    reg [31:0] max_in_norm;
    always @(posedge clk) begin
        parsed_max_1 <= parsed_pkt_tx_TDATA[31:0];
        parsed_max_2 <= parsed_max_1;
        parsed_max_3 <= parsed_max_2;
        if (m_axis_max_tvalid && m_axis_max_tready) begin
            s_axis_max_tvalid = 1'b1;
            input_norm_ready = 1'b1;
            //whether to switch or not
            if (m_axis_max_result_tdata[2] == 1'b1) begin
                s_axis_max_tdata = parsed_max_3;
            end
            //tlast clear
            if (m_axis_max_tlast == 1'b1) begin
                max_in_norm = s_axis_max_tdata;
                s_axis_max_tdata = 32'hFF7FFFFF;
            end
        end
        else if (pkt_tx_TVALID_int && input_norm_ready && s_axis_max_tvalid) begin
            input_norm_ready = 1'b0;
            s_axis_max_tvalid = 1'b0;
        end
        if(sub_max_valid) begin
            max_in_norm = 32'hFF7FFFFF;
        end
    end
    
    wire m_axis_min_tvalid;
    reg m_axis_min_tready = 1'b1;
    wire m_axis_min_tlast;
    wire [7:0] m_axis_min_result_tdata;
    
    reg [31:0] s_axis_min_tdata = 32'h7F7FFFFF;
    reg s_axis_min_tvalid = 1'b1;
    
    Max_comparator min_comparator_inst (
        .aclk(clk),                                  // input wire aclk
        .s_axis_a_tvalid(pkt_tx_TVALID_int && input_norm_ready),            // input wire s_axis_a_tvalid
        .s_axis_a_tready(),            // output wire s_axis_a_tready
        .s_axis_a_tdata(parsed_pkt_tx_TDATA[31:0]),              // input wire [31 : 0] s_axis_a_tdata
        .s_axis_a_tlast(parsed_pkt_tx_TDATA[32]),              // input wire s_axis_a_tlast
        .s_axis_b_tvalid(s_axis_min_tvalid),            // input wire s_axis_b_tvalid
        .s_axis_b_tready(),            // output wire s_axis_b_tready
        .s_axis_b_tdata(s_axis_min_tdata[31:0]),              // input wire [31 : 0] s_axis_b_tdata
        .m_axis_result_tvalid(m_axis_min_tvalid),  // output wire m_axis_result_tvalid
        .m_axis_result_tready(m_axis_min_tready),  // input wire m_axis_result_tready
        .m_axis_result_tdata(m_axis_min_result_tdata),   // output wire [7 : 0] m_axis_result_tdata
        .m_axis_result_tlast(m_axis_min_tlast)    // output wire m_axis_result_tlast
    );
    
    reg [31:0] parsed_min_1,parsed_min_2, parsed_min_3;
    reg [31:0] min_in_norm;
    reg [31:0] current_min_in_norm;
    always @(posedge clk) begin
        parsed_min_1 <= parsed_pkt_tx_TDATA[31:0];
        parsed_min_2 <= parsed_min_1;
        parsed_min_3 <= parsed_min_2;
        if (m_axis_min_tvalid && m_axis_min_tready) begin
            s_axis_min_tvalid = 1'b1;
            //input_norm_ready = 1'b1;
            //whether to switch or not
            if (m_axis_min_result_tdata[1] == 1'b1) begin
                s_axis_min_tdata = parsed_pkt_tx_TDATA[31:0];
            end
            //tlast clear
            if (m_axis_min_tlast == 1'b1) begin
                min_in_norm = s_axis_min_tdata;
                current_min_in_norm = min_in_norm;
                s_axis_min_tdata = 32'h7F7FFFFF;
            end
        end
        else if (pkt_tx_TVALID_int && input_norm_ready && s_axis_min_tvalid) begin
            //input_norm_ready = 1'b0;
            s_axis_min_tvalid = 1'b0;
        end
        if(sub_min_valid) begin
            min_in_norm = 32'h7F7FFFFF;
        end
    end
    
    reg sub_max_valid, sub_min_valid;
    always @(posedge clk) begin
        sub_max_valid <= m_axis_max_tlast && m_axis_max_tvalid;
        sub_min_valid <= m_axis_min_tlast && m_axis_min_tvalid;
    end
    
    
    wire [31:0] m_axis_result_tdata_sub;
    wire m_axis_result_tvalid_sub, m_axis_result_tready_sub, m_axis_result_tlast_sub;
    
    floating_point_0 substraction_norm_inst (
      .aclk(clk),                                  // input wire aclk
      .s_axis_a_tvalid(sub_max_valid),            // input wire s_axis_a_tvalid
      .s_axis_a_tready(),            // output wire s_axis_a_tready
      .s_axis_a_tdata(max_in_norm),              // input wire [31 : 0] s_axis_a_tdata
      .s_axis_b_tvalid(sub_min_valid),            // input wire s_axis_b_tvalid
      .s_axis_b_tready(),            // output wire s_axis_b_tready
      .s_axis_b_tdata(min_in_norm),              // input wire [31 : 0] s_axis_b_tdata
      .s_axis_b_tlast(1'b1),              // input wire s_axis_b_tlast
      .m_axis_result_tvalid(m_axis_result_tvalid_sub),  // output wire m_axis_result_tvalid
      .m_axis_result_tready(m_axis_result_tlast_div),  // input wire m_axis_result_tready
      .m_axis_result_tdata(m_axis_result_tdata_sub),    // output wire [31 : 0] m_axis_result_tdata
      .m_axis_result_tlast(m_axis_result_tlast_sub)    // output wire m_axis_result_tlast
    );
    
    
    
    
    
    reg sub_min_tvalid_long;
    
     always @(posedge clk) begin
        if (sub_min_valid == 1'b1) begin
            sub_min_tvalid_long = 1'b1;
        end
        else if (parsed_pkt_tx_TDATA_result[32] == 1'b1) begin
            sub_min_tvalid_long = 1'b0;
        end
    end
    
    
    wire [31:0] m_axis_up_tdata_sub;
    wire m_axis_up_tvalid_sub, m_axis_up_tready_sub, m_axis_up_tlast_sub;
     floating_point_0 substraction_norm_up_inst (
      .aclk(clk),                                  // input wire aclk
      .s_axis_a_tvalid(pkt_tx_TVALID_int_result),            // input wire s_axis_a_tvalid
      .s_axis_a_tready(input_result_ready),            // output wire s_axis_a_tready
      .s_axis_a_tdata(parsed_pkt_tx_TDATA_result[31:0]),              // input wire [31 : 0] s_axis_a_tdata
      .s_axis_b_tvalid(sub_min_tvalid_long),            // input wire s_axis_b_tvalid
      .s_axis_b_tready(),            // output wire s_axis_b_tready
      .s_axis_b_tdata(current_min_in_norm),              // input wire [31 : 0] s_axis_b_tdata
      .s_axis_b_tlast(parsed_pkt_tx_TDATA_result[32]),              // input wire s_axis_b_tlast
      .m_axis_result_tvalid(m_axis_up_tvalid_sub),  // output wire m_axis_result_tvalid
      .m_axis_result_tready(m_axis_up_tready_sub),  // input wire m_axis_result_tready
      .m_axis_result_tdata(m_axis_up_tdata_sub),    // output wire [31 : 0] m_axis_result_tdata
      .m_axis_result_tlast(m_axis_up_tlast_sub)    // output wire m_axis_result_tlast
    );
    
     reg sub_div_tvalid_long;    
     always @(posedge clk) begin
        if (m_axis_up_tvalid_sub_pip == 1'b1) begin
            sub_div_tvalid_long = 1'b1;
        end
        else if (m_axis_up_tvalid_sub_pip == 1'b1) begin
            sub_div_tvalid_long = 1'b0;
        end
    end
    
    wire m_axis_result_tvalid_div;
    wire m_axis_result_tready_div;
    wire m_axis_result_tlast_div;
    wire [31:0] m_axis_result_tdata_div;
   
   
    wire m_axis_up_tvalid_sub_pip;
    wire m_axis_up_tready_sub_pip;
    wire [31:0] m_axis_up_tdata_sub_pip;
    wire m_axis_up_tlast_sub_pip;
    
    axis_pipeline_register #(
        .DATA_WIDTH(32),
        .USER_ENABLE(0),
        .LENGTH(10)
    ) axis_pipeline_register_inst(
        .clk(clk),
        .rst(0),
        .s_axis_tdata(m_axis_up_tdata_sub),
        .s_axis_tvalid(m_axis_up_tvalid_sub),
        .s_axis_tready(m_axis_up_tready_sub),
        .s_axis_tlast(m_axis_up_tlast_sub),
        .m_axis_tdata(m_axis_up_tdata_sub_pip),
        .m_axis_tvalid(m_axis_up_tvalid_sub_pip),
        .m_axis_tready(m_axis_up_tready_sub_pip),
        .m_axis_tlast(m_axis_up_tlast_sub_pip)
    );   
   
  
    floating_point_3 div_floating_point (
      .aclk(clk),                                  // input wire aclk
      .s_axis_a_tvalid(m_axis_up_tvalid_sub_pip),            // input wire s_axis_a_tvalid
      .s_axis_a_tready(m_axis_up_tready_sub_pip),            // output wire s_axis_a_tready
      .s_axis_a_tdata(m_axis_up_tdata_sub_pip),              // input wire [31 : 0] s_axis_a_tdata
      .s_axis_a_tlast(m_axis_up_tlast_sub_pip),              // input wire s_axis_a_tlast
      .s_axis_b_tvalid(sub_div_tvalid_long),            // input wire s_axis_b_tvalid
      .s_axis_b_tready(),            // output wire s_axis_b_tready
      .s_axis_b_tdata(m_axis_result_tdata_sub),              // input wire [31 : 0] s_axis_b_tdata
      .m_axis_result_tvalid(m_axis_result_tvalid_div),  // output wire m_axis_result_tvalid
      .m_axis_result_tready(1'b1),  // input wire m_axis_result_tready
      .m_axis_result_tdata(m_axis_result_tdata_div),    // output wire [31 : 0] m_axis_result_tdata
      .m_axis_result_tlast(m_axis_result_tlast_div)    // output wire m_axis_result_tlast
    );
    
    
     
    wire [32:0] output_payload;
    wire output_tvalid;
    wire output_tready;  
     
   nukv_fifogen #(
        .DATA_SIZE(32 + 1),
        .ADDR_BITS(9)
    ) result_fifo_inst(
        .clk(clk),
        .s_axis_tvalid(m_axis_result_tvalid_div),
        .s_axis_tready(),
        .s_axis_tdata({m_axis_result_tlast_div, m_axis_result_tdata_div}),
        .m_axis_tvalid(output_tvalid),
        .m_axis_tready(output_tready),
        .m_axis_tdata(output_payload)
    );
        
    assign output_tready = (meta_TVALID_out == 1'b1)? 1: 0;
        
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
            end
            else begin
                pkt_tx_TDATA_payload[512] = 1'b0;
            end
        end
        else begin
               tx_data_TVALID = 1'b0;
        end
    end
    
    
    
endmodule
