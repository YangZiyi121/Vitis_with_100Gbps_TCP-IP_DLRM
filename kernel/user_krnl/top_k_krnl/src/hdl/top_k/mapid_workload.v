`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 09/13/2025 03:59:37 PM
// Design Name: 
// Module Name: mapid_workload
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


module mapid_workload
#(ECHO  = 16'd0, MAPID = 16'd2, LOG = 16'd3, NORM=16'd5, ID_WIDTH = 16)
(
    input wire clk,
    input wire [512:0] rx_TDATA,
    input wire rx_TVALID,
    output wire rx_TREADY,
    input wire [31:0] meta_TDATA,
    input wire [15:0] workload_selection, 
    output wire [512:0] pkt_tx_TDATA_payload, //add tlast
    output wire tx_data_TVALID,
    input  wire tx_data_TREADY,
    output wire [31:0] meta_TDATA_out, 
    output wire meta_TVALID_out
  );
    
    reg rx_TVALID_int;
    
    /**selection**/
    always @* begin
       if(workload_selection[3:0] == MAPID) begin
           rx_TVALID_int = rx_TVALID;
       end 
       else begin
           rx_TVALID_int = 0;
       end
    end
  
  //Convert from Hash to Ids
  
  // URAM-based ID map - parameterized for flexibility
  localparam IDMAP_ADDR_BITS = 16; // 65536 entries to match COE file
  (* ram_style = "ultra" *) reg [ID_WIDTH-1:0] id_map [0:(1<<IDMAP_ADDR_BITS)-1];
  
  initial begin
//`ifdef SYNTHESIS
    // Synthesis: initialize ROM from a hex/mem file added to the project sources
    // Ensure "idmap_weights.mem" is in the project (set as Memory Initialization File)
    $readmemh("/home/yangz0e/Desktop/DLRM_test_on_Board/Vitis_with_100Gbps_TCP-IP_DLRM/kernel/user_krnl/top_k_krnl/src/hdl/top_k/idmap_weights.mem", id_map);
//`else
    // Simulation-only path: zero-initialize then load from TSV
    // for (idmap_i = 0; idmap_i < (1<<IDMAP_ADDR_BITS); idmap_i = idmap_i + 1) begin
    //   id_map[idmap_i] = {ID_WIDTH{1'b0}};
    // end
    // // Simulation-only: load sparse mapping from TSV: <key> <value>
    // idmap_fd = $fopen("/home/yangz0e/Desktop/DLRM_workload_simulation/Multi_tenant_simulation.srcs/sources_1/new/sparse_idmap_min1000.txt", "r");
    // if (idmap_fd != 0) begin
    //   idmap_cnt = 0;
    //   while (!$feof(idmap_fd) && idmap_cnt < 41709) begin
    //     if ($fgets(idmap_line, idmap_fd)) begin
    //       idmap_r = $sscanf(idmap_line, "%h %d", idmap_key, idmap_val);
    //       if (idmap_r == 2) begin
    //         id_map[idmap_key[IDMAP_ADDR_BITS-1:0]] = idmap_val[ID_WIDTH-1:0];
    //         idmap_cnt = idmap_cnt + 1;
    //       end
    //     end
    //   end
    //   $fclose(idmap_fd);
    // end
     //$readmemh("/home/yangz0e/Desktop/DLRM_workload_simulation/Multi_tenant_simulation.srcs/sources_1/idmap_weights.mem", id_map);
//`endif
end

wire FIFO_output_TVALID;
wire FIFO_output_TREADY_int;
wire [512+32:0] FIFO_output_TDATA;  

// Data preprocessing: check pattern and conditionally shift
wire [512:0] processed_rx_TDATA;
wire pattern_match = (rx_TDATA[447:0] == 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF);

// Separate configuration data from normal data
wire is_config_line = pattern_match;
wire [512:0] config_data = {rx_TDATA[512], {4'hf, rx_TDATA[511:500]}, rx_TDATA[495:0]}; // Shifted configuration data

// Normal data goes through regular processing, config data goes to separate FIFO
assign processed_rx_TDATA = rx_TDATA; // Don't modify normal data here



// Separate normal data and configuration data
//wire normal_data_valid = rx_TVALID_int && !is_config_line;
wire config_data_valid = rx_TVALID_int && is_config_line;
wire normal_data_ready, config_data_ready;

// Main processing FIFO for normal data
nukv_fifogen #(
    .DATA_SIZE(513+32), // tlast + tdata
    .ADDR_BITS(8)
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

// Configuration data FIFO
wire config_fifo_tvalid;
reg config_fifo_tready = 1;
wire [512+32:0] config_fifo_tdata;

nukv_fifogen #(
    .DATA_SIZE(513+32), // tlast + tdata
    .ADDR_BITS(8)
) config_fifo_inst (
    .clk(clk),
    .rst(0),
    .s_axis_tvalid(config_data_valid),
    .s_axis_tready(config_data_ready),
    .s_axis_tdata({meta_TDATA, config_data}),
    .m_axis_tvalid(config_fifo_tvalid),
    .m_axis_tready(config_fifo_tready),
    .m_axis_tdata(config_fifo_tdata)
);

// // Combine ready signals for backpressure
// assign rx_TREADY = is_config_line ? config_data_ready : normal_data_ready;
  
  // Stream parser: now outputs two 32-bit words per cycle on 65-bit bus
  wire parser_tvalid;
  wire parser_tready;
  wire [31:0] parser_meta;
  wire parser_meta_tvalid;
  wire [64:0] parsed_bus;
  wire [63:0] parsed_words_data_w = parsed_bus[63:0];
  wire        parsed_words_tlast_w = parsed_bus[64];
  wire [31:0] parsed_word0 = parsed_words_data_w[31:0];
  wire [31:0] parsed_word1 = parsed_words_data_w[63:32];
  
  mapid_parser parser_inst(
      .clk(clk),
      .rx_TDATA(FIFO_output_TDATA),
      .rx_TVALID(FIFO_output_TVALID),
      .rx_TREADY(FIFO_output_TREADY_int),
      .tx_TDATA(parsed_bus),
      .tx_TVALID(parser_tvalid),
      .tx_TREADY(parser_tready),
      .metadata(parser_meta),
      .metadata_tvalid(parser_meta_tvalid)
  );
  
  // Backpressure into parser from mapping pipeline
  assign parser_tready = 1'b1; // always ready (downstream FIFOs can be added if needed)
 
 // Internal metadata signals before filtering
wire meta_TVALID_out_internal;
wire [31:0] meta_TDATA_out_internal;

nukv_fifogen #(
   .DATA_SIZE(32),
   .ADDR_BITS(8)
) metadata_inst(
   .clk(clk),
   .s_axis_tvalid(parser_meta_tvalid),
   .s_axis_tready(),
   //.s_axis_tdata({meta_TDATA_calculated, meta_TDATA[15:0]}),
   .s_axis_tdata(parser_meta),
   .m_axis_tvalid(meta_TVALID_out_internal),
   .m_axis_tready(tx_data_TVALID && pkt_tx_TDATA_payload[512]),
   .m_axis_tdata(meta_TDATA_out_internal)
); 
   
  // Dual URAM lookups with 1-cycle latency (two reads per cycle)
  reg [IDMAP_ADDR_BITS-1:0] lookup_addr_reg0 = 0;
  reg [IDMAP_ADDR_BITS-1:0] lookup_addr_reg1 = 0;
  reg lookup_tlast_pair = 0;
  reg lookup_valid_pair = 0;
  reg [ID_WIDTH-1:0] mapped_id_reg0 = 0;
  reg [ID_WIDTH-1:0] mapped_id_reg1 = 0;
  reg frame_end_pending = 0;

  always @(posedge clk) begin
    if (parser_tvalid) begin
      lookup_addr_reg0 <= parsed_word0[IDMAP_ADDR_BITS-1:0];
      lookup_addr_reg1 <= parsed_word1[IDMAP_ADDR_BITS-1:0];
      lookup_tlast_pair <= parsed_words_tlast_w;
      lookup_valid_pair <= 1'b1;
    end else begin
      lookup_valid_pair <= 1'b0;
    end
    // Missing entries default to 0 due to zero-initialization
    mapped_id_reg0 <= id_map[lookup_addr_reg0];
    mapped_id_reg1 <= id_map[lookup_addr_reg1];
  end

  // Pair FIFO: carries two mapped IDs and a single TLAST for the pair
  wire pair_fifo_tvalid;
  wire pair_fifo_tready;
  wire [2*ID_WIDTH:0] pair_fifo_tdata; // {tlast, id1, id0}

  nukv_fifogen #(
      .DATA_SIZE(1 + 2*ID_WIDTH),
      .ADDR_BITS(8)
  ) pair_fifo_inst (
      .clk(clk),
      .rst(0),
      .s_axis_tvalid(lookup_valid_pair),
      .s_axis_tready(),
      .s_axis_tdata({lookup_tlast_pair, mapped_id_reg1, mapped_id_reg0}),
      .m_axis_tvalid(pair_fifo_tvalid),
      .m_axis_tready(pair_fifo_tready),
      .m_axis_tdata(pair_fifo_tdata)
  );
  assign pair_fifo_tready = 1'b1;
  
  // Repack into 512-bit output with tlast propagation
  // Always pack as 32-bit words regardless of ID_WIDTH
  reg [4:0] pack_count = 0; // 0..15 (16 32-bit words fit in 512 bits)
  reg [512:0] pkt_tx_TDATA_payload_reg = 0;
  reg tx_data_TVALID_reg = 0;
  
  // Zero-extend ID_WIDTH to 32 bits for consistent output formatting
  wire [ID_WIDTH-1:0] pair_id0 = pair_fifo_tdata[ID_WIDTH-1:0];
  wire [ID_WIDTH-1:0] pair_id1 = pair_fifo_tdata[2*ID_WIDTH-1:ID_WIDTH];
  wire                 pair_tlast = pair_fifo_tdata[2*ID_WIDTH];
  wire [31:0] output_word0_32bit = {16'b0, pair_id0};
  wire [31:0] output_word1_32bit = {16'b0, pair_id1};
  
  always @(posedge clk) begin
    tx_data_TVALID_reg = 1'b0;
    if (pair_fifo_tvalid & pair_fifo_tready) begin
      // Insert two 32-bit words per cycle: newest pair at MSB side
      pkt_tx_TDATA_payload_reg[511:0] = {output_word1_32bit, output_word0_32bit, pkt_tx_TDATA_payload_reg[511:64]};
      // Latch frame end until emission of a full 512-bit beat
      if (pair_tlast) begin
        frame_end_pending = 1'b1;
      end
      if (pack_count >= 5'd14) begin // 14 + 2 = 16 words per beat
        pkt_tx_TDATA_payload_reg[512] = frame_end_pending;
        tx_data_TVALID_reg = 1'b1;
        pack_count = 0;
        frame_end_pending = 1'b0;
      end else begin
        pack_count = pack_count + 5'd2;
      end
    end
  end
  

  // Internal signals before FIFO - combine normal processed data and config bypass data
  // Configuration data bypass logic - read from config FIFO when needed
  reg [512:0] pkt_tx_TDATA_payload_reg_int;
  reg tx_data_TVALID_reg_int;


  always @(posedge clk) begin
    pkt_tx_TDATA_payload_reg_int <= pkt_tx_TDATA_payload_reg;
    tx_data_TVALID_reg_int <= tx_data_TVALID_reg;
     if (pkt_tx_TDATA_payload_reg_int[512] == 1 && tx_data_TVALID_reg_int == 1) begin
        config_fifo_tready = 1'b1;
     end
     else if(config_fifo_tvalid && config_fifo_tready) begin
        config_fifo_tready = 1'b0;
     end
  end
  
  wire [512:0] internal_pkt_tx_TDATA =
    (config_fifo_tvalid && config_fifo_tready) ? config_fifo_tdata[512:0] :
    (tx_data_TVALID_reg ? pkt_tx_TDATA_payload_reg : 513'b0);
  wire internal_tx_data_TVALID = (config_fifo_tvalid && config_fifo_tready) || tx_data_TVALID_reg;
  
  // Output FIFO with controlled readout
  wire output_fifo_tvalid;
  wire output_fifo_tready;
  wire [512:0] output_fifo_tdata;
  
  nukv_fifogen #(
      .DATA_SIZE(513), // 512-bit data + 1 tlast bit
      .ADDR_BITS(8)
  ) output_fifo_inst (
      .clk(clk),
      .rst(0),
      .s_axis_tvalid(internal_tx_data_TVALID),
      .s_axis_tready(), // Always ready to accept data
      .s_axis_tdata(internal_pkt_tx_TDATA),
      .m_axis_tvalid(output_fifo_tvalid),
      .m_axis_tready(output_fifo_tready),
      .m_axis_tdata(output_fifo_tdata)
  );
  
  // Output control logic: wait for TLAST in FIFO, then start outputting until TLAST is sent out
  reg outputting = 0;
  
  always @(posedge clk) begin
      if (!outputting && output_fifo_tvalid && internal_pkt_tx_TDATA[512] && meta_TVALID_out) begin
          // Start outputting when TLAST is detected in FIFO and metadata is ready
          outputting <= 1'b1;
      end else if (outputting && output_fifo_tvalid && output_fifo_tready && output_fifo_tdata[512]) begin
          // Stop outputting after the TLAST packet has been transmitted
          outputting <= 1'b0;
      end
  end
  
  // Output filtering logic: detect special config lines and filter them out
  wire is_output_special_config = output_fifo_tdata[499:496] == 4'hf;
  
  // Filter out special config lines at output
  wire filtered_output_valid = output_fifo_tvalid && outputting && !is_output_special_config;
  wire filtered_output_ready = is_output_special_config ? 1'b1 : tx_data_TREADY;
   
  
  // Only read from FIFO when we're in outputting mode
  assign output_fifo_tready = outputting && filtered_output_ready;
  assign pkt_tx_TDATA_payload = output_fifo_tdata;
  assign tx_data_TVALID = filtered_output_valid;
  
  // Apply metadata filtering: subtract adjustment from top 16 bits, preserve bottom 16 bits
  assign meta_TDATA_out = meta_TDATA_out_internal;
  assign meta_TVALID_out = meta_TVALID_out_internal;
  
  endmodule