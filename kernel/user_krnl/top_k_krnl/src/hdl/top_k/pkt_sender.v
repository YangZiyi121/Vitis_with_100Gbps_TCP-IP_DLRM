`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 03/17/2023 11:41:12 AM
// Design Name:
// Module Name: packet_parser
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
 
module pkt_sender (
        input wire clk,
        input wire rst,

        input wire [512+32-1 + 1: 0] pkt_rx_TDATA,  //metadata + tlast + tdata
        input wire                pkt_rx_TVALID,
        output reg                pkt_rx_TREADY,

        input wire [63:0]    s_axis_tx_status_TDATA,
        input wire           s_axis_tx_status_TVALID,
        output wire          s_axis_tx_status_TREADY,

        output wire [31:0]   m_axis_tx_metadata_TDATA,
        output wire          m_axis_tx_metadata_TVALID,
        input wire           m_axis_tx_metadata_TREADY,
        
        output wire [511:0]  m_axis_tx_data_TDATA,
        output reg           m_axis_tx_data_TVALID,
        output reg [64:0] 	 m_axis_tx_data_TKEEP,
        output wire         	 m_axis_tx_data_TLAST,
        input wire           m_axis_tx_data_TREADY        
    ); 

    wire status_tx_TVALID;
    reg  status_tx_TREADY;
    wire status_tx_TDATA;
    // Gated upstream TX status intake to map one-to-one with metadata sends
    reg  need_status; // set after metadata handshake; cleared after one status accepted
    wire filtered_status_valid;
    wire filtered_status_ready;
    
    //FIFO for storing status (accept only when a metadata was sent)
    nukv_fifogen #(
        .DATA_SIZE(1),
        .ADDR_BITS(8)
    ) fifo_status (
        .clk(clk),
        .rst(rst),
        .s_axis_tvalid(filtered_status_valid),
        .s_axis_tready(filtered_status_ready),
        .s_axis_tdata(s_axis_tx_status_TDATA[62:62]), // 1'b0: OK 1'b1: Error (Send to closed conn)
        .m_axis_tvalid(status_tx_TVALID),
        .m_axis_tready(status_tx_TREADY),
        .m_axis_tdata(status_tx_TDATA)
    );

    // Gate upstream status stream: only pull one status per metadata handshake
    assign filtered_status_valid   = s_axis_tx_status_TVALID && need_status;
    assign s_axis_tx_status_TREADY = 1'b1;

    always @(posedge clk) begin
        if (m_axis_tx_metadata_TVALID) begin
            need_status <= 1'b1;
        end
        // Clear after accepting one status into FIFO
        else if (status_tx_TVALID && status_tx_TREADY) begin
            need_status <= 1'b0;
        end
    end
    
    /**********/    
    reg [511 + 1:0]  payload_rx_TDATA;
    reg          payload_rx_TVALID;
    wire         payload_rx_TREADY;

    wire         payload_tx_TVALID;
    reg          payload_tx_TREADY = 0;
    
    wire [512: 0] output_tx;
    
    
  axis_data_fifo_513 fifo_payload (
  .s_axis_aresetn(1'b1),  // input wire s_axis_aresetn
  .s_axis_aclk(clk),        // input wire s_axis_aclk
  .s_axis_tvalid(payload_rx_TVALID),    // input wire s_axis_tvalid
  .s_axis_tready(payload_rx_TREADY),    // output wire s_axis_tready
  .s_axis_tdata(payload_rx_TDATA),      // input wire [519 : 0] s_axis_tdata
  .m_axis_tvalid(payload_tx_TVALID),    // output wire m_axis_tvalid
  .m_axis_tready(payload_tx_TREADY),    // input wire m_axis_tready
  .m_axis_tdata(output_tx)      // output wire [519 : 0] m_axis_tdata
);
  
    assign m_axis_tx_data_TLAST = output_tx[512] && m_axis_tx_data_TVALID;
    assign m_axis_tx_data_TDATA = output_tx[511:0];

    /**********/

    //reg [31:0]  metadata_rx_TDATA;//original 16-bit
    reg         metadata_rx_TVALID;
    wire        metadata_rx_TREADY = 1;
    //For debug
    wire [31:0] metadata_notification;
    assign metadata_notification = pkt_rx_TDATA[512 + 32: 512 + 1];

    
    nukv_fifogen #(
        .DATA_SIZE(32),
        .ADDR_BITS(10)
    ) fifo_metadata (
        .clk(clk),
        .rst(rst),
        .s_axis_tvalid(payload_rx_TVALID && pkt_rx_TDATA[512]),
        .s_axis_tready(metadata_rx_TREADY),
        .s_axis_tdata(metadata_notification),
        .m_axis_tvalid(m_axis_tx_metadata_TVALID),
        .m_axis_tready(m_axis_tx_metadata_TREADY),
        .m_axis_tdata(m_axis_tx_metadata_TDATA)
    );   
    /**********/



reg payload_tx_ready_hold = 0;
reg good_status_consumed = 0;

always @(posedge clk) begin
    if (rst) begin
        payload_tx_ready_hold <= 1'b0;
        good_status_consumed <= 1'b0;
    end else if (status_tx_TREADY == 1'b1 && status_tx_TVALID == 1'b1 && status_tx_TDATA == 1'b0) begin
        // Good status consumed - enable data transmission for the next packet
        good_status_consumed <= 1'b1;
        payload_tx_ready_hold <= 1'b1;
    end else if (payload_tx_ready_hold == 1'b1 && payload_tx_TVALID == 1'b1 && m_axis_tx_data_TREADY == 1'b1 && output_tx[512] == 1'b1) begin
        // End of packet (TLAST transferred): reset both flags
        payload_tx_ready_hold <= 1'b0;
        good_status_consumed <= 1'b0;
    end
end

reg m_axis_tx_data_TVALID_inst = 0;
always @(*) begin
    //metadata_rx_TDATA = pkt_rx_TDATA[512+16-1 + 1 : 512 + 1]; // Packet Size: 64 Byte
    payload_rx_TDATA = pkt_rx_TDATA[511 + 1:0]; //tlast + tdata
    pkt_rx_TREADY = metadata_rx_TREADY & payload_rx_TREADY;
    payload_rx_TVALID = pkt_rx_TREADY & pkt_rx_TVALID;
    m_axis_tx_data_TKEEP = 64'hFFFFFFFFFFFFFFFFF;

    if (status_tx_TVALID == 1'b1 && status_tx_TDATA == 1'b1) begin
        // Error status: consume and ignore it immediately
        payload_tx_TREADY = 1'b0;
        m_axis_tx_data_TVALID = 1'b0;
        status_tx_TREADY = 1'b1;
    end else if (status_tx_TVALID == 1'b1 && status_tx_TDATA == 1'b0 && good_status_consumed == 1'b0) begin
        // Good status available but not yet consumed: consume it
        payload_tx_TREADY = 1'b0;
        m_axis_tx_data_TVALID = 1'b0;
        status_tx_TREADY = 1'b1;
    end else begin
        // Normal operation: data valid only after good status has been consumed
        payload_tx_TREADY = payload_tx_ready_hold;
        m_axis_tx_data_TVALID = payload_tx_TVALID & payload_tx_TREADY & good_status_consumed;
        status_tx_TREADY = 1'b0;
    end
end

endmodule