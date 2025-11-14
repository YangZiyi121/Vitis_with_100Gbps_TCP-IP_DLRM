`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05/17/2023 02:42:04 PM
// Design Name: 
// Module Name: pkt_logic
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


module pkt_logic
#(ECHO  = 16'd0, SPARSE_TRANSFER = 16'd1, MAPID = 16'd2, LOG = 16'd3, NORM=16'd5, SPARSE_TRANSFER_2 = 16'd6)
(
    input wire clk,
    input wire rst,
    input wire [512+88-1 + 1 : 0] pkt_rx_TDATA,
    input wire pkt_rx_TVALID,
    output wire pkt_rx_TREADY,
    output reg [512+32-1 + 1: 0] pkt_tx_TDATA,
    output reg pkt_tx_TVALID,
    input wire pkt_tx_TREADY
);

/**dispatcher**/

wire [512 + 32 + 32 + 16: 0] pkt_out_TDATA;  //{packet_size, workload_selection,  session_ID, rx_TDATA}
wire pkt_out_TVALID;
wire pkt_out_TREADY;


dispatcher dispatcher_inst(
    .clk(clk),
    .rx_TDATA(pkt_rx_TDATA),
    .rx_TVALID(pkt_rx_TVALID),
    .rx_TREADY(pkt_rx_TREADY),
    .tx_TDATA(pkt_out_TDATA),  
    .tx_TVALID(pkt_out_TVALID),
    .tx_TREADY(pkt_out_TREADY)
    );

/**scheduler**/
wire [512 + 32 + 16 :0] pkt_rx_TDATA_int; // {16-bit Workload_type. 32-bit ConnID, 512+1 payload}
wire pkt_rx_TVALID_int;

scheduler scheduler_inst
(
    .clk(clk),
    .rx_TDATA( pkt_out_TDATA),
    .rx_TVALID(pkt_out_TVALID),
    .rx_TREADY(pkt_out_TREADY),
    .tx_TDATA(pkt_rx_TDATA_int),
    .tx_TVALID(pkt_rx_TVALID_int),
    .tx_TREADY(pkt_rx_TREADY_int)
);

// Feedback logic for MAPID workload
wire mapid_feedback_condition;
wire [512:0] mapid_feedback_data;
wire mapid_feedback_active;
wire mapid_feedback_valid;
reg mapid_feedback_state; // Internal state register
reg [15:0] feedback_workload_selection_reg;
wire [15:0] feedback_workload_selection;

// Check if MAPID output has configuration pattern but [512:500] is not all 'f'
assign mapid_feedback_condition = (pkt_tx_TDATA_payload_MAPID[447:0] == 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) && 
                                  (pkt_tx_TDATA_payload_MAPID[499:496] == (ECHO || SPARSE_TRANSFER || LOG || NORM)) && // Not all 'f' in bits [512:500] (13 bits)
                                  pkt_tx_TVALID_MAPID;

assign mapid_feedback_data = pkt_tx_TDATA_payload_MAPID;

// Make feedback_active combinational - active immediately on condition or during state
assign mapid_feedback_active = mapid_feedback_condition || mapid_feedback_state;

// Make feedback_workload_selection combinational - immediate when condition detected
assign feedback_workload_selection = mapid_feedback_condition ? 
    {12'hfff, pkt_tx_TDATA_payload_MAPID[499:496]} : // Use current MAPID output immediately
    feedback_workload_selection_reg; // Use registered value during ongoing feedback

// Feedback state register: tracks multi-cycle feedback until TLAST
always @(posedge clk) begin
    if (rst) begin
        mapid_feedback_state <= 1'b0;
        feedback_workload_selection_reg <= 0;
    end else begin
        if (mapid_feedback_condition && !mapid_feedback_state) begin
            // Start feedback state when condition is met
            mapid_feedback_state <= 1'b1;
            feedback_workload_selection_reg <= {12'hfff, pkt_tx_TDATA_payload_MAPID[499:496]};
        end else if (mapid_feedback_state && pkt_tx_TVALID_MAPID && pkt_tx_TDATA_payload_MAPID[512]) begin
            // Stop feedback when TLAST is encountered
            mapid_feedback_state <= 1'b0;
        end
    end
end

assign mapid_feedback_valid = mapid_feedback_active && pkt_tx_TVALID_MAPID;


// Modified scheduler input: add chaining FIFO for MAPID feedback and gate switching at TLAST
wire [512 + 32 + 16 :0] scheduler_input_TDATA; // 561-bit muxed bus: {16'wtype, 32'meta, 513'payload}
wire scheduler_input_TVALID;
reg scheduler_input_TREADY;

// Feedback chaining FIFO (to avoid preemption mid-frame)
wire [512 + 32 + 16 :0] feedback_chain_s_axis_tdata;
wire feedback_chain_s_axis_tvalid;
wire feedback_chain_s_axis_tready;
wire [512 + 32 + 16 :0] feedback_chain_m_axis_tdata;
wire feedback_chain_m_axis_tvalid;
wire feedback_chain_m_axis_tready;

assign feedback_chain_s_axis_tdata  = {feedback_workload_selection, meta_TDATA_out_MAPID, mapid_feedback_data};
assign feedback_chain_s_axis_tvalid = mapid_feedback_valid;

nukv_fifogen #(
    .DATA_SIZE (512 + 32 + 16 + 1), // 561 bits
    .ADDR_BITS(8)
) FEEDBACK_CHAIN_FIFO (
    .clk(clk),
    .s_axis_tvalid(feedback_chain_s_axis_tvalid),
    .s_axis_tready(feedback_chain_s_axis_tready),
    .s_axis_tdata (feedback_chain_s_axis_tdata),
    .m_axis_tvalid(feedback_chain_m_axis_tvalid),
    .m_axis_tready(feedback_chain_m_axis_tready),
    .m_axis_tdata (feedback_chain_m_axis_tdata)
);

// Source select FSM: 0 = normal scheduler, 1 = feedback (drain FIFO)
reg use_feedback;

wire [512 + 32 + 16 :0] normal_src_tdata  = pkt_rx_TDATA_int;
wire                      normal_src_tvalid = pkt_rx_TVALID_int;
wire                      normal_src_tready;

wire [512 + 32 + 16 :0] fb_src_tdata      = feedback_chain_m_axis_tdata;
wire                      fb_src_tvalid     = feedback_chain_m_axis_tvalid;
wire                      fb_src_tready;

// Muxed output to workloads
assign scheduler_input_TDATA  = use_feedback ? fb_src_tdata  : normal_src_tdata;
assign scheduler_input_TVALID = use_feedback ? fb_src_tvalid : normal_src_tvalid;

// Backpressure per selected source
wire pkt_rx_TREADY_int;
assign normal_src_tready           = !use_feedback && scheduler_input_TREADY;
assign fb_src_tready               =  use_feedback && scheduler_input_TREADY;
assign pkt_rx_TREADY_int           =  normal_src_tready; // propagate ready only to scheduler when selected
assign feedback_chain_m_axis_tready = fb_src_tready;     // drain feedback FIFO only when selected

// Switch sources only on frame boundaries (TLAST in bit [512])
always @(posedge clk) begin
    if (rst) begin
        use_feedback <= 1'b0;
    end else begin
        if (!use_feedback) begin
            // If feedback available, switch immediately if idle; else wait for normal TLAST handshake
            if (fb_src_tvalid) begin
                if (!normal_src_tvalid) begin
                    use_feedback <= 1'b1;
                end else if (normal_src_tvalid && scheduler_input_TREADY && normal_src_tdata[512]) begin
                    use_feedback <= 1'b1;
                end
            end
        end else begin
            // Stay on feedback until FIFO drains (no valid data)
            if (!fb_src_tvalid) begin
                use_feedback <= 1'b0;
            end
        end
    end
end

// Effective workload selection comes from the muxed scheduler input bus
wire [15:0] effective_workload_selection = scheduler_input_TDATA[512 + 32 + 16: 512 + 32 + 1];


/*Workload modules*/

wire [512:0] pkt_tx_TDATA_payload_echo;
wire [512:0] pkt_tx_TDATA_payload_LOG;
wire [512:0] pkt_tx_TDATA_payload_NORM;
wire [512:0] pkt_tx_TDATA_payload_MAPID;
wire [512:0] pkt_tx_TDATA_payload_SPARSE;
wire [512:0] pkt_tx_TDATA_payload_SPARSE_2;

reg [31:0] meta_TDATA_out;
wire [31:0] meta_TDATA_out_echo, meta_TDATA_out_LOG, meta_TDATA_out_NORM;
wire [31:0] meta_TDATA_out_MAPID;
wire [31:0] meta_TDATA_out_SPARSE;
wire [31:0] meta_TDATA_out_SPARSE_2;

reg meta_TVALID_out;
wire meta_TVALID_out_echo, meta_TVALID_out_LOG, meta_TVALID_out_NORM;
wire meta_TVALID_out_MAPID;
wire meta_TVALID_out_SPARSE;
wire meta_TVALID_out_SPARSE_2;
wire pkt_rx_TREADY_echo_int, pkt_rx_TREADY_LOG_int, pkt_rx_TREADY_NORM_int;
wire pkt_rx_TREADY_MAPID_int;
wire pkt_rx_TREADY_SPARSE_int;
wire pkt_rx_TREADY_SPARSE_2_int;
wire pkt_tx_TVALID_echo, pkt_tx_TVALID_LOG, pkt_tx_TVALID_NORM;
wire pkt_tx_TVALID_MAPID;
wire pkt_tx_TVALID_SPARSE;
wire pkt_tx_TVALID_SPARSE_2;

/* For receiving */
always@* begin
   case (scheduler_input_TDATA[512 + 32 + 4: 512 + 32 + 1]) 
       ECHO: begin 
             scheduler_input_TREADY = pkt_rx_TREADY_echo_int;
             end
       SPARSE_TRANSFER: begin
             scheduler_input_TREADY = pkt_rx_TREADY_SPARSE_int;
             end
       SPARSE_TRANSFER_2: begin
             scheduler_input_TREADY = pkt_rx_TREADY_SPARSE_2_int;
             end
       MAPID: begin
             scheduler_input_TREADY = pkt_rx_TREADY_MAPID_int;
             end 
       LOG :begin 
             scheduler_input_TREADY = pkt_rx_TREADY_LOG_int;
            end 
       NORM :begin 
             scheduler_input_TREADY = pkt_rx_TREADY_NORM_int;
            end
       default: begin
             scheduler_input_TREADY = pkt_rx_TREADY_echo_int;
            end
   endcase
end


echo_workload echo_workload_inst(
    .clk(clk),
    .rx_TDATA(scheduler_input_TDATA[512:0]),
    .rx_TVALID(scheduler_input_TVALID),
    .rx_TREADY(pkt_rx_TREADY_echo_int),
    .meta_TDATA(scheduler_input_TDATA[512+32: 512+1]),
    .workload_selection(scheduler_input_TDATA[512 + 32 + 16: 512 + 32 + 1]),
    .pkt_tx_TDATA_payload(pkt_tx_TDATA_payload_echo),
    .tx_data_TVALID(pkt_tx_TVALID_echo),
    .tx_data_TREADY(1'b1),
    .meta_TDATA_out(meta_TDATA_out_echo),
    .meta_TVALID_out(meta_TVALID_out_echo)
);


transfer_to_sparse transfer_to_sparse_inst(
    .clk(clk),
    .rx_TDATA(scheduler_input_TDATA[512:0]),
    .rx_TVALID(scheduler_input_TVALID),
    .rx_TREADY(pkt_rx_TREADY_SPARSE_int),
    .meta_TDATA(scheduler_input_TDATA[512+32: 512+1]),
    .workload_selection(effective_workload_selection),
    .pkt_tx_TDATA_payload(pkt_tx_TDATA_payload_SPARSE),
    .tx_data_TVALID(pkt_tx_TVALID_SPARSE),
    .tx_data_TREADY(1'b1),
    .meta_TDATA_out(meta_TDATA_out_SPARSE),
    .meta_TVALID_out(meta_TVALID_out_SPARSE)
);

transfer_to_sparse_2 transfer_to_sparse_2_inst(
    .clk(clk),
    .rx_TDATA(scheduler_input_TDATA[512:0]),
    .rx_TVALID(scheduler_input_TVALID),
    .rx_TREADY(pkt_rx_TREADY_SPARSE_2_int),
    .meta_TDATA(scheduler_input_TDATA[512+32: 512+1]),
    .workload_selection(effective_workload_selection),
    .pkt_tx_TDATA_payload(pkt_tx_TDATA_payload_SPARSE_2),
    .tx_data_TVALID(pkt_tx_TVALID_SPARSE_2),
    .tx_data_TREADY(1'b1),
    .meta_TDATA_out(meta_TDATA_out_SPARSE_2),
    .meta_TVALID_out(meta_TVALID_out_SPARSE_2)
);


mapid_workload mapid_workload_inst(
    .clk(clk),
    .rx_TDATA(scheduler_input_TDATA[512:0]),
    .rx_TVALID(scheduler_input_TVALID),
    .rx_TREADY(pkt_rx_TREADY_MAPID_int),
    .meta_TDATA(scheduler_input_TDATA[512+32: 512+1]),
    .workload_selection(scheduler_input_TDATA[512 + 32 + 16: 512 + 32 + 1]), 
    .pkt_tx_TDATA_payload(pkt_tx_TDATA_payload_MAPID),
    .tx_data_TVALID(pkt_tx_TVALID_MAPID),
    .tx_data_TREADY(1'b1),
    .meta_TDATA_out(meta_TDATA_out_MAPID),
    .meta_TVALID_out(meta_TVALID_out_MAPID)
);


Logistic_workload Logistic_workload_inst(
    .clk(clk),
    .rx_TDATA(scheduler_input_TDATA[512:0]),
    .rx_TVALID(scheduler_input_TVALID),
    .rx_TREADY(pkt_rx_TREADY_LOG_int),
    .meta_TDATA(scheduler_input_TDATA[512+32: 512+1]),
    .workload_selection(scheduler_input_TDATA[512 + 32 + 16: 512 + 32 + 1]), 
    .pkt_tx_TDATA_payload(pkt_tx_TDATA_payload_LOG),
    .tx_data_TVALID(pkt_tx_TVALID_LOG),
    .tx_data_TREADY(1'b1),
    .meta_TDATA_out(meta_TDATA_out_LOG),
    .meta_TVALID_out(meta_TVALID_out_LOG)
);


Normalization_workload NORM_workload_inst(
    .clk(clk),
    .rx_TDATA(scheduler_input_TDATA[512:0]),
    .rx_TVALID(scheduler_input_TVALID),
    .rx_TREADY(pkt_rx_TREADY_NORM_int),
    .meta_TDATA(scheduler_input_TDATA[512+32: 512+1]),
    .workload_selection(scheduler_input_TDATA[512 + 32 + 16: 512 + 32 + 1]), 
    .pkt_tx_TDATA_payload(pkt_tx_TDATA_payload_NORM),
    .tx_data_TVALID(pkt_tx_TVALID_NORM),
    .tx_data_TREADY(1'b1),
    .meta_TDATA_out(meta_TDATA_out_NORM),
    .meta_TVALID_out(meta_TVALID_out_NORM)
);


reg pkt_tx_TVALID_result_FIFO_echo, pkt_tx_TVALID_result_FIFO_LOG, pkt_tx_TVALID_result_FIFO_NORM;
reg [512:0] pkt_tx_TDATA_payload_echo_reg, pkt_tx_TDATA_payload_LOG_reg, pkt_tx_TDATA_payload_NORM_reg;
reg [31:0] meta_TDATA_out_echo_reg, meta_TDATA_out_LOG_reg, meta_TDATA_out_NORM_reg;

reg pkt_tx_TVALID_result_FIFO_MAPID;
reg [512:0] pkt_tx_TDATA_payload_MAPID_reg;
reg [31:0] meta_TDATA_out_MAPID_reg;

reg pkt_tx_TVALID_result_FIFO_SPARSE;
reg [512:0] pkt_tx_TDATA_payload_SPARSE_reg;
reg [31:0] meta_TDATA_out_SPARSE_reg;

reg pkt_tx_TVALID_result_FIFO_SPARSE_2;
reg [512:0] pkt_tx_TDATA_payload_SPARSE_2_reg;
reg [31:0] meta_TDATA_out_SPARSE_2_reg;


/*results of remaining workloads, generate input of FIFO, flow control*/
always@(posedge clk) begin
     pkt_tx_TDATA_payload_echo_reg <= pkt_tx_TDATA_payload_echo; 
     meta_TDATA_out_echo_reg <= meta_TDATA_out_echo;   //metadata size exactly the same
     pkt_tx_TVALID_result_FIFO_echo <= pkt_tx_TVALID_echo;

     pkt_tx_TDATA_payload_SPARSE_reg <= pkt_tx_TDATA_payload_SPARSE;
     meta_TDATA_out_SPARSE_reg <= meta_TDATA_out_SPARSE[31:0];
     pkt_tx_TVALID_result_FIFO_SPARSE <= meta_TVALID_out_SPARSE && pkt_tx_TVALID_SPARSE;

     pkt_tx_TDATA_payload_SPARSE_2_reg <= pkt_tx_TDATA_payload_SPARSE_2;
     meta_TDATA_out_SPARSE_2_reg <= meta_TDATA_out_SPARSE_2[31:0];
     pkt_tx_TVALID_result_FIFO_SPARSE_2 <= meta_TVALID_out_SPARSE_2 && pkt_tx_TVALID_SPARSE_2;

     pkt_tx_TDATA_payload_LOG_reg <= pkt_tx_TDATA_payload_LOG; 
     meta_TDATA_out_LOG_reg <= meta_TDATA_out_LOG[31:0]; 
     pkt_tx_TVALID_result_FIFO_LOG <= meta_TVALID_out_LOG && pkt_tx_TVALID_LOG;

     pkt_tx_TDATA_payload_NORM_reg <= pkt_tx_TDATA_payload_NORM; 
     meta_TDATA_out_NORM_reg <= meta_TDATA_out_NORM[31:0];
     pkt_tx_TVALID_result_FIFO_NORM <= meta_TVALID_out_NORM && pkt_tx_TVALID_NORM;

     pkt_tx_TDATA_payload_MAPID_reg <= pkt_tx_TDATA_payload_MAPID;
     meta_TDATA_out_MAPID_reg <= meta_TDATA_out_MAPID[31:0];
     // Block MAPID output when feedback is active - don't send to pkt_sender
     pkt_tx_TVALID_result_FIFO_MAPID <= (meta_TVALID_out_MAPID && pkt_tx_TVALID_MAPID) && !mapid_feedback_active;
end   


wire pkt_tx_TREADY_echo, pkt_tx_TREADY_LOG, pkt_tx_TREADY_NORM;
wire pkt_tx_TREADY_MAPID;
wire pkt_tx_TREADY_SPARSE;
wire pkt_tx_TREADY_SPARSE_2;
//Put result into each FIFO
wire [512 + 32 + 1 -1: 0] pkt_tx_TDATA_echo_out, pkt_tx_TDATA_LOG_out, pkt_tx_TDATA_NORM_out;
wire [512 + 32 + 1 -1: 0] pkt_tx_TDATA_MAPID_out;
wire [512 + 32 + 1 -1: 0] pkt_tx_TDATA_SPARSE_out;
wire [512 + 32 + 1 -1: 0] pkt_tx_TDATA_SPARSE_2_out;
wire pkt_tx_TVALID_echo_out, pkt_tx_TVALID_LOG_out, pkt_tx_TVALID_NORM_out;
wire pkt_tx_TVALID_MAPID_out;
wire pkt_tx_TVALID_SPARSE_out;
wire pkt_tx_TVALID_SPARSE_2_out;
reg output_ready_echo, output_ready_LOG, output_ready_NORM;
reg output_ready_MAPID;
reg output_ready_SPARSE;
reg output_ready_SPARSE_2;

nukv_fifogen #(
    .DATA_SIZE (512 + 32 + 1), //data + meta
    .ADDR_BITS(9)
) Echo_FIFO (
    .clk(clk),
    .s_axis_tvalid(pkt_tx_TVALID_result_FIFO_echo),
    .s_axis_tready(pkt_tx_TREADY_echo),
    //.s_axis_tdata({meta_TDATA_out_echo_reg, 1'b1, pkt_tx_TDATA_payload_echo_reg}),
    .s_axis_tdata({meta_TDATA_out_echo_reg, pkt_tx_TDATA_payload_echo_reg}),
    .m_axis_tvalid(pkt_tx_TVALID_echo_out),
    .m_axis_tready(output_ready_echo),
    .m_axis_tdata(pkt_tx_TDATA_echo_out)
);


nukv_fifogen #(
    .DATA_SIZE (512 + 32 + 1), //data + meta
    .ADDR_BITS(8)
) SPARSE_FIFO (
    .clk(clk),
    .s_axis_tvalid(pkt_tx_TVALID_result_FIFO_SPARSE),
    .s_axis_tready(pkt_tx_TREADY_SPARSE),
    .s_axis_tdata({meta_TDATA_out_SPARSE_reg, pkt_tx_TDATA_payload_SPARSE_reg}),
    .m_axis_tvalid(pkt_tx_TVALID_SPARSE_out),
    .m_axis_tready(output_ready_SPARSE),
    .m_axis_tdata(pkt_tx_TDATA_SPARSE_out)
);

nukv_fifogen #(
    .DATA_SIZE (512 + 32 + 1), //data + meta
    .ADDR_BITS(8)
) SPARSE_2_FIFO (
    .clk(clk),
    .s_axis_tvalid(pkt_tx_TVALID_result_FIFO_SPARSE_2),
    .s_axis_tready(pkt_tx_TREADY_SPARSE_2),
    .s_axis_tdata({meta_TDATA_out_SPARSE_2_reg, pkt_tx_TDATA_payload_SPARSE_2_reg}),
    .m_axis_tvalid(pkt_tx_TVALID_SPARSE_2_out),
    .m_axis_tready(output_ready_SPARSE_2),
    .m_axis_tdata(pkt_tx_TDATA_SPARSE_2_out)
);


wire pkt_tx_TVALID_result_FIFO_LOG_pip;
wire pkt_tx_TREADY_LOG_pip;
wire [552-1: 0] pkt_tx_TDATA_LOG_pip;

axis_pipeline_register #(
    .DATA_WIDTH(552),
    .USER_ENABLE(0),
    .LENGTH(10),
    .LAST_ENABLE(0)
) axis_pipeline_LOG_inst(
    .clk(clk),
    .rst(0),
    .s_axis_tdata({7'b0,meta_TDATA_out_LOG_reg, pkt_tx_TDATA_payload_LOG_reg}),
    .s_axis_tvalid(pkt_tx_TVALID_result_FIFO_LOG),
    .s_axis_tready(pkt_tx_TREADY_LOG),
    .m_axis_tdata(pkt_tx_TDATA_LOG_pip),
    .m_axis_tvalid(pkt_tx_TVALID_result_FIFO_LOG_pip),
    .m_axis_tready(pkt_tx_TREADY_LOG_pip)
); 

axis_data_fifo_3 LOG_FIFO(
  .s_axis_aresetn(1'b1),  // input wire s_axis_aresetn
  .s_axis_aclk(clk),        // input wire s_axis_aclk
  .s_axis_tvalid(pkt_tx_TVALID_result_FIFO_LOG_pip),    // input wire s_axis_tvalid
  .s_axis_tready(pkt_tx_TREADY_LOG_pip),    // output wire s_axis_tready
  .s_axis_tdata(pkt_tx_TDATA_LOG_pip),      // input wire [551 : 0] s_axis_tdata
  .m_axis_tvalid(pkt_tx_TVALID_LOG_out),    // output wire m_axis_tvalid
  .m_axis_tready(output_ready_LOG),    // input wire m_axis_tready
  .m_axis_tdata(pkt_tx_TDATA_LOG_out)      // output wire [551 : 0] m_axis_tdata
);


wire pkt_tx_TVALID_result_FIFO_Norm_pip;
wire pkt_tx_TREADY_Norm_pip;
wire [552-1: 0] pkt_tx_TDATA_Norm_pip;

axis_pipeline_register #(
    .DATA_WIDTH(552),
    .USER_ENABLE(0),
    .LENGTH(10),
    .LAST_ENABLE(0)
) axis_pipeline_Norm_inst(
    .clk(clk),
    .rst(0),
    .s_axis_tdata({7'b0, meta_TDATA_out_NORM_reg, pkt_tx_TDATA_payload_NORM_reg}),
    .s_axis_tvalid(pkt_tx_TVALID_result_FIFO_NORM),
    .s_axis_tready(pkt_tx_TREADY_NORM),
    .m_axis_tdata(pkt_tx_TDATA_Norm_pip),
    .m_axis_tvalid(pkt_tx_TVALID_result_FIFO_Norm_pip),
    .m_axis_tready(pkt_tx_TREADY_Norm_pip)
); 

axis_data_fifo_3 NORM_FIFO(
  .s_axis_aresetn(1'b1),  // input wire s_axis_aresetn
  .s_axis_aclk(clk),        // input wire s_axis_aclk
  .s_axis_tvalid(pkt_tx_TVALID_result_FIFO_Norm_pip),    // input wire s_axis_tvalid
  .s_axis_tready(pkt_tx_TREADY_Norm_pip),    // output wire s_axis_tready
  .s_axis_tdata(pkt_tx_TDATA_Norm_pip),      // input wire [551 : 0] s_axis_tdata
  .m_axis_tvalid(pkt_tx_TVALID_NORM_out),    // output wire m_axis_tvalid
  .m_axis_tready(output_ready_NORM),    // input wire m_axis_tready
  .m_axis_tdata(pkt_tx_TDATA_NORM_out)      // output wire [551 : 0] m_axis_tdata
);


wire pkt_tx_TVALID_result_FIFO_MAPID_pip;
wire pkt_tx_TREADY_MAPID_pip;
wire [552-1: 0] pkt_tx_TDATA_MAPID_pip;

axis_pipeline_register #(
    .DATA_WIDTH(552),
    .USER_ENABLE(0),
    .LENGTH(10),
    .LAST_ENABLE(0)
) axis_pipeline_MAPID_inst(
    .clk(clk),
    .rst(0),
    .s_axis_tdata({7'b0,meta_TDATA_out_MAPID_reg, pkt_tx_TDATA_payload_MAPID_reg}),
    .s_axis_tvalid(pkt_tx_TVALID_result_FIFO_MAPID),
    .s_axis_tready(pkt_tx_TREADY_MAPID),
    .m_axis_tdata(pkt_tx_TDATA_MAPID_pip),
    .m_axis_tvalid(pkt_tx_TVALID_result_FIFO_MAPID_pip),
    .m_axis_tready(pkt_tx_TREADY_MAPID_pip)
);

axis_data_fifo_3 MAPID_FIFO(
  .s_axis_aresetn(1'b1),  // input wire s_axis_aresetn
  .s_axis_aclk(clk),        // input wire s_axis_aclk
  .s_axis_tvalid(pkt_tx_TVALID_result_FIFO_MAPID_pip),    // input wire s_axis_tvalid
  .s_axis_tready(pkt_tx_TREADY_MAPID_pip),    // output wire s_axis_tready
  .s_axis_tdata(pkt_tx_TDATA_MAPID_pip),      // input wire [551 : 0] s_axis_tdata
  .m_axis_tvalid(pkt_tx_TVALID_MAPID_out),    // output wire m_axis_tvalid
  .m_axis_tready(output_ready_MAPID),    // input wire m_axis_tready
  .m_axis_tdata(pkt_tx_TDATA_MAPID_out)      // output wire [551 : 0] m_axis_tdata
);


reg [3:0] current_workload = 0; // register to keep track of the current workload (round-robin among ECHO->SPARSE->SPARSE_2->MAPID->LOG->NORM)
reg free_0 = 1, free_1 = 1, free_2 = 1, free_3 = 1, free_4 = 1, free_5 = 1;


always @(posedge clk) begin
    if (current_workload == ECHO) begin
        if (pkt_tx_TVALID_echo_out) begin
            output_ready_echo = pkt_tx_TREADY;
            output_ready_SPARSE = 0;
            output_ready_SPARSE_2 = 0;
            output_ready_MAPID = 0;
            output_ready_LOG = 0;
            output_ready_NORM = 0;
            free_0 = 0;
            if (pkt_tx_TDATA_echo_out[512] == 1'b1) begin
                current_workload = SPARSE_TRANSFER; // Switch to SPARSE_TRANSFER
                free_0 = 1;
            end
        end
        else begin 
            if (free_0 == 1) begin
                current_workload = SPARSE_TRANSFER;
                output_ready_echo = 0;
            end
        end
    end else if (current_workload == SPARSE_TRANSFER) begin
        if (pkt_tx_TVALID_SPARSE_out) begin
            output_ready_SPARSE = pkt_tx_TREADY;
            output_ready_echo = 0;
            output_ready_MAPID = 0;
            output_ready_LOG = 0;
            output_ready_NORM = 0;
            free_1 = 0;
            if (pkt_tx_TDATA_SPARSE_out[512] == 1'b1) begin
                current_workload = SPARSE_TRANSFER_2; // Switch to SPARSE_TRANSFER_2
                free_1 = 1;
            end
        end
        else begin 
            if (free_1 == 1) begin
                current_workload = SPARSE_TRANSFER_2;
                output_ready_SPARSE = 0;
            end
        end
    end else if (current_workload == SPARSE_TRANSFER_2) begin
        if (pkt_tx_TVALID_SPARSE_2_out) begin
            output_ready_SPARSE_2 = pkt_tx_TREADY;
            output_ready_echo = 0;
            output_ready_SPARSE = 0;
            output_ready_MAPID = 0;
            output_ready_LOG = 0;
            output_ready_NORM = 0;
            free_2 = 0;
            if (pkt_tx_TDATA_SPARSE_2_out[512] == 1'b1) begin
                current_workload = MAPID; // Switch to MAPID
                free_2 = 1;
            end
        end
        else begin 
            if (free_2 == 1) begin
                current_workload = MAPID;
                output_ready_SPARSE_2 = 0;
            end
        end
    end else if (current_workload == MAPID) begin
        if (pkt_tx_TVALID_MAPID_out) begin
            output_ready_MAPID = pkt_tx_TREADY;
            output_ready_echo = 0;
            output_ready_SPARSE = 0;
            output_ready_SPARSE_2 = 0;
            output_ready_LOG = 0;
            output_ready_NORM = 0;
            free_3 = 0;
            if (pkt_tx_TDATA_MAPID_out[512] == 1'b1) begin
                current_workload = LOG; // Switch to LOG
                free_3 = 1;
            end
        end
        else begin 
            if (free_3 == 1) begin
                current_workload = LOG;
                output_ready_MAPID = 0;
            end
        end
    end else if (current_workload == LOG) begin
        if (pkt_tx_TVALID_LOG_out) begin
            output_ready_LOG = pkt_tx_TREADY;
            output_ready_echo = 0;
            output_ready_SPARSE = 0;
            output_ready_SPARSE_2 = 0;
            output_ready_MAPID = 0;
            output_ready_NORM = 0;
            free_4 = 0;
            if (pkt_tx_TDATA_LOG_out[512] == 1'b1) begin
                current_workload = NORM; // Switch to NORM
                free_4 = 1;
            end
        end
        else begin 
            if (free_4 == 1) begin
                current_workload = NORM;
                output_ready_LOG = 0;
            end
        end
    end else if (current_workload == NORM) begin
        if (pkt_tx_TVALID_NORM_out) begin
            output_ready_NORM = pkt_tx_TREADY;
            output_ready_echo = 0;
            output_ready_SPARSE = 0;
            output_ready_SPARSE_2 = 0;
            output_ready_MAPID = 0;
            output_ready_LOG = 0;
            free_5 = 0;
            if (pkt_tx_TDATA_NORM_out[512] == 1'b1) begin
                current_workload = ECHO; // Switch back to ECHO
                free_5 = 1;
            end
        end
        else begin
            if(free_5 == 1) begin
                current_workload = ECHO;
                output_ready_NORM = 0;
            end
        end
    end else begin
        output_ready_echo = 0;
        output_ready_SPARSE = 0;
        output_ready_SPARSE_2 = 0;
        output_ready_MAPID = 0;
        output_ready_LOG = 0;
        output_ready_NORM = 0;
        current_workload = 0; // Default to echo if no valid workload
    end
end

always @* begin
    if(pkt_tx_TVALID_echo_out && output_ready_echo) begin
        pkt_tx_TDATA = pkt_tx_TDATA_echo_out;
        pkt_tx_TVALID = pkt_tx_TVALID_echo_out && output_ready_echo;
    end
    
    else if (pkt_tx_TVALID_SPARSE_out && output_ready_SPARSE) begin
        pkt_tx_TDATA = pkt_tx_TDATA_SPARSE_out;
        pkt_tx_TVALID = pkt_tx_TVALID_SPARSE_out && output_ready_SPARSE;
    end
    
    else if (pkt_tx_TVALID_SPARSE_2_out && output_ready_SPARSE_2) begin
        pkt_tx_TDATA = pkt_tx_TDATA_SPARSE_2_out;
        pkt_tx_TVALID = pkt_tx_TVALID_SPARSE_2_out && output_ready_SPARSE_2;
    end
    
    else if (pkt_tx_TVALID_MAPID_out && output_ready_MAPID) begin
        pkt_tx_TDATA = pkt_tx_TDATA_MAPID_out;
        pkt_tx_TVALID = pkt_tx_TVALID_MAPID_out && output_ready_MAPID;
    end
    
    else if (pkt_tx_TVALID_LOG_out && output_ready_LOG) begin
        pkt_tx_TDATA = pkt_tx_TDATA_LOG_out;
        pkt_tx_TVALID = pkt_tx_TVALID_LOG_out && output_ready_LOG;
    end
    
    else if (pkt_tx_TVALID_NORM_out && output_ready_NORM) begin
        pkt_tx_TDATA = pkt_tx_TDATA_NORM_out;
        pkt_tx_TVALID = pkt_tx_TVALID_NORM_out && output_ready_NORM;
    end
    else begin
       pkt_tx_TVALID = 0;
    end
end


//assign pkt_tx_TDATA = {meta_TDATA_out, 1'b1, pkt_tx_TDATA_payload};

endmodule
