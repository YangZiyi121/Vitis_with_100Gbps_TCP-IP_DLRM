`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 09/16/2025 10:58:40 AM
// Design Name: 
// Module Name: transfer_to_sparse
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: Convert dense tensor to sparse format with values, indices, and offsets
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////

module transfer_to_sparse_2
#(parameter SPARSE = 4'd6, FEATURE_NUMBER = 26)
(
    input wire clk,
    input wire [512:0] rx_TDATA,
    input wire rx_TVALID,
    output wire rx_TREADY,
    input wire [31:0] meta_TDATA,
    input wire [15:0] workload_selection, 
    output wire [512:0] pkt_tx_TDATA_payload,
    output wire tx_data_TVALID,
    input wire tx_data_TREADY,
    output wire [31:0] meta_TDATA_out,
    output wire  meta_TVALID_out
);

    reg rx_TVALID_int;
    
    // Workload selection logic
    always @* begin
       if(workload_selection[3:0] == SPARSE) begin
           rx_TVALID_int = rx_TVALID;
       end 
       else begin
           rx_TVALID_int = 0;
       end
    end

    // FIFO for input buffering
    wire FIFO_output_TVALID;
    wire FIFO_output_TREADY_int;
    wire [512+32:0] FIFO_output_TDATA;  

    nukv_fifogen #(
        .DATA_SIZE(513+32), // tlast + tdata + metadata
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

    // Parser: split 512-bit payload into individual feature words
    wire parser_tvalid;
    wire parser_tready;
    wire [32:0] parsed_word_data_w;  // [32] = tlast, [31:0] = data
    wire [15:0] tx_session_id;
    wire tx_session_id_tvalid;
    
    spare_parser #(
        .FEATURE_NUMBER(FEATURE_NUMBER)
    ) parser_inst(
        .clk(clk),
        .rx_TDATA(FIFO_output_TDATA),
        .rx_TVALID(FIFO_output_TVALID),
        .rx_TREADY(FIFO_output_TREADY_int),
        .tx_TDATA(parsed_word_data_w),
        .tx_TVALID(parser_tvalid),
        .tx_TREADY(parser_tready),
        .tx_session_id(tx_session_id),
        .tx_session_id_tvalid(tx_session_id_tvalid)
    );

    
    wire [15:0] active_session_id;
    wire active_session_id_tvalid;
    
    // Pulse when a 512-bit output beat with TLAST is produced by the packer
    reg tlast_pack_pulse = 1'b0;
    // Captured metadata to push alongside TLAST
    reg [31:0] meta_data_to_push;
    
    nukv_fifogen #(
        .DATA_SIZE(16),
        .ADDR_BITS(8)
    ) metadata_inst(
        .clk(clk),
        .s_axis_tvalid(tx_session_id_tvalid),
        .s_axis_tready(),
        .s_axis_tdata(tx_session_id),
        .m_axis_tvalid(active_session_id_tvalid),
        .m_axis_tready(tlast_pack_pulse),
        .m_axis_tdata(active_session_id)
    );

    // Sparse conversion core logic
    // State machine for sparse tensor generation
    localparam [1:0] IDLE = 2'b00,
                     COLLECT_BATCH = 2'b01,
                     OUTPUT_VALUES = 2'b10,
                     OUTPUT_OFFSETS = 2'b11;
    
    // Batch processing registers
    reg [4:0] feature_count = 5'b0;  // 0 to 25 (26 features)
    reg [31:0] row_count = 32'b0;    // Count of rows processed
    reg [31:0] total_non_zero_count = 32'b0; // Total count of non-zero values across all rows
    reg [31:0] output_count = 32'b0;   // Counter for output phase
    
    // Storage for row boundaries
    reg [31:0] row_splits_buffer [0:31]; // Row splits: [0, row0_end, row1_end, ...]
    reg [31:0] current_row_non_zeros = 32'b0; // Non-zeros in current row
    
    // Control signals
    reg batch_complete = 1'b0;
    reg collecting_data = 1'b0;
    
    // State machine registers
    reg [1:0] current_state = IDLE, next_state;
    
    // Sparse output signals
    reg [31:0] sparse_tensor_TDATA_reg = 32'b0;
    reg sparse_tensor_TLAST_reg = 1'b0;
    reg sparse_tensor_TVALID_reg = 1'b0;
    
    // Connect parser to sparse conversion
    assign parser_tready = (current_state == COLLECT_BATCH);
    
    // Initialize buffers
    integer i;
    initial begin
        for (i = 0; i < 32; i = i + 1) begin
            row_splits_buffer[i] = 32'b0;
        end
        row_splits_buffer[0] = 32'b0; // Start offset always 0
    end
    
    // State machine - combinational logic
    always @(*) begin
        next_state = current_state;
        case (current_state)
            IDLE: begin
                if (parser_tvalid) begin
                    next_state = COLLECT_BATCH;
                end
            end
            
            COLLECT_BATCH: begin
                if (batch_complete) begin
                    next_state = OUTPUT_OFFSETS;
                end
            end
            
            
            OUTPUT_OFFSETS: begin
                if (output_count >= row_count + 1) begin // Row splits: [0, row0_end, row1_end, ...]
                    next_state = IDLE;
                end
            end
        endcase
    end
    
    // State machine - sequential logic
    always @(posedge clk) begin
        current_state <= next_state;
        
        case (current_state)
            IDLE: begin
                feature_count <= 5'b0;
                row_count <= 32'b0;
                total_non_zero_count <= 32'b0;
                current_row_non_zeros <= 32'b0;
                output_count <= 32'b0;
                batch_complete <= 1'b0;
                collecting_data <= 1'b0;
                sparse_tensor_TVALID_reg <= 1'b0;
                sparse_tensor_TLAST_reg <= 1'b0;
            end
            
            COLLECT_BATCH: begin
                collecting_data <= 1'b1;

                // Default: do not emit a value unless a non-zero arrives
                sparse_tensor_TVALID_reg <= 1'b0;
                sparse_tensor_TLAST_reg  <= 1'b0;
                
                if (parser_tvalid && parser_tready) begin
                    // Stream out non-zero values immediately
                    if (parsed_word_data_w[31:0] != 32'b0) begin
                        sparse_tensor_TDATA_reg  <= parsed_word_data_w[31:0];
                        sparse_tensor_TVALID_reg <= 1'b1;
                        total_non_zero_count     <= total_non_zero_count + 1;
                        current_row_non_zeros    <= current_row_non_zeros + 1;
                    end
                    
                    // Always increment feature count
                    feature_count <= feature_count + 1;
                    
                    // Check if we've completed a row (processed all FEATURE_NUMBER features)
                    if (feature_count == FEATURE_NUMBER - 1) begin
                        feature_count <= 5'b0; // Reset for next row
                        row_count <= row_count + 1;
                        // Record the end index of this row (after processing the non-zero above)
                        if (parsed_word_data_w[31:0] != 32'b0) begin
                            // If current feature is non-zero, end index is total_non_zero_count + 1
                            row_splits_buffer[row_count + 1] <= total_non_zero_count + 1;
                        end else begin
                            // If current feature is zero, end index is current total_non_zero_count
                            row_splits_buffer[row_count + 1] <= total_non_zero_count;
                        end
                        current_row_non_zeros <= 32'b0;
                    end
                    
                    // Check for end of batch (when tlast is asserted from parser)
                    if (parsed_word_data_w[32] == 1'b1) begin // tlast indicates end of batch
                        batch_complete <= 1'b1;
                        output_count <= 32'b0;
                        // If we're ending mid-row, record the final split
                        if (feature_count != FEATURE_NUMBER - 1) begin
                            row_count <= row_count + 1;
                            if (parsed_word_data_w[31:0] != 32'b0) begin
                                row_splits_buffer[row_count + 1] <= total_non_zero_count + 1;
                            end else begin
                                row_splits_buffer[row_count + 1] <= total_non_zero_count;
                            end
                        end
                    end
                end
            end
            
            

            
            OUTPUT_OFFSETS: begin
                sparse_tensor_TVALID_reg <= 1'b1;
                
                if (output_count <= row_count) begin
                    sparse_tensor_TDATA_reg <= row_splits_buffer[output_count]; // Row splits
                    // Only assert tlast on the very last row split
                    sparse_tensor_TLAST_reg <= (output_count == row_count) ? 1'b1 : 1'b0;
                    output_count <= output_count + 1;
                end else begin
                    sparse_tensor_TVALID_reg <= 1'b0;
                    // Reset for next batch
                    feature_count <= 5'b0;
                    row_count <= 32'b0;
                    total_non_zero_count <= 32'b0;
                    current_row_non_zeros <= 32'b0;
                    batch_complete <= 1'b0;
                end
            end
        endcase
    end

    // Output packing logic - repack sparse data into 512-bit output
    reg [4:0] pack_count = 0; // 0..15 (16 32-bit words fit in 512 bits)
    reg [512:0] pkt_tx_TDATA_payload_reg = 0;
    reg tx_data_TVALID_reg = 0;
    reg frame_end_pending = 0;
    reg force_output = 0; // Flag to force output of partial line
    reg [15:0] output_dataline_count = 0;

    always @(posedge clk) begin
        tx_data_TVALID_reg <= 1'b0;
        force_output <= 1'b0;
        
        // Default: no TLAST pulse this cycle
        tlast_pack_pulse <= 1'b0;
        
        if (sparse_tensor_TVALID_reg) begin
            // Shift right: insert newest word at MSB, push older words toward LSB
            pkt_tx_TDATA_payload_reg[511:0] <= {sparse_tensor_TDATA_reg, pkt_tx_TDATA_payload_reg[511:32]};
            
            // Check if this completes a full line (16 words)
            if (pack_count == 15) begin // Full 512-bit line (16 32-bit words)
                // Set tlast if this word has tlast or if frame_end_pending
                pkt_tx_TDATA_payload_reg[512] <= sparse_tensor_TLAST_reg || frame_end_pending;
                tx_data_TVALID_reg <= 1'b1;
                pack_count <= 0;
                frame_end_pending <= 1'b0;
                // Count each 512-bit (64-byte) output data line
                output_dataline_count <= output_dataline_count + 1;
                // Fire TLAST pulse when emitting a TLAST line
                if (sparse_tensor_TLAST_reg || frame_end_pending) begin
                    tlast_pack_pulse <= 1'b1;
                end
            end else begin
                pack_count <= pack_count + 1;
                // Latch frame end until emission of a full 512-bit beat
                if (sparse_tensor_TLAST_reg) begin
                    frame_end_pending <= 1'b1;
                    force_output <= 1'b1; // Force output when tlast is received
                end
            end
        end
        
        // Force output of partial line when tlast is received (with zero padding)
        if (force_output && pack_count != 0) begin
            // Zero out the lower bits that weren't filled
            case (pack_count)
                5'd1:  pkt_tx_TDATA_payload_reg[479:0]  <= 480'b0;
                5'd2:  pkt_tx_TDATA_payload_reg[447:0]  <= 448'b0;
                5'd3:  pkt_tx_TDATA_payload_reg[415:0]  <= 416'b0;
                5'd4:  pkt_tx_TDATA_payload_reg[383:0]  <= 384'b0;
                5'd5:  pkt_tx_TDATA_payload_reg[351:0]  <= 352'b0;
                5'd6:  pkt_tx_TDATA_payload_reg[319:0]  <= 320'b0;
                5'd7:  pkt_tx_TDATA_payload_reg[287:0]  <= 288'b0;
                5'd8:  pkt_tx_TDATA_payload_reg[255:0]  <= 256'b0;
                5'd9:  pkt_tx_TDATA_payload_reg[223:0]  <= 224'b0;
                5'd10: pkt_tx_TDATA_payload_reg[191:0]  <= 192'b0;
                5'd11: pkt_tx_TDATA_payload_reg[159:0]  <= 160'b0;
                5'd12: pkt_tx_TDATA_payload_reg[127:0]  <= 128'b0;
                5'd13: pkt_tx_TDATA_payload_reg[95:0]   <= 96'b0;
                5'd14: pkt_tx_TDATA_payload_reg[63:0]   <= 64'b0;
                5'd15: pkt_tx_TDATA_payload_reg[31:0]   <= 32'b0;
                default: ; // pack_count = 0, no padding needed
            endcase
            pkt_tx_TDATA_payload_reg[512] <= 1'b1; // Set tlast
            tx_data_TVALID_reg <= 1'b1;
            pack_count <= 0;
            frame_end_pending <= 1'b0;
            // Count the partial output data line
            output_dataline_count <= output_dataline_count + 1;
            // Fire TLAST pulse for forced partial line
            tlast_pack_pulse <= 1'b1;
        end
        
        // Prepare next-frame metadata when a TLAST is produced by the packer
        if (tlast_pack_pulse) begin
            meta_data_to_push <= {output_dataline_count * 16'd64, active_session_id };
            output_dataline_count <= 16'b0;
            // Start output window for this frame
            buffered_payload_run <= 1'b1;
        end
        
        // Close output window once the TLAST beat transfers out
        if (buffered_payload_TVALID && buffered_payload_TREADY && buffered_payload_TDATA[512]) begin
            buffered_payload_run <= 1'b0;
        end
        
        // Detect frame start at the output (on VALID handshake) and load current metadata
        if (start_of_frame_w) begin
            in_frame <= 1'b1;
            meta_TDATA_out_reg <= meta_data_to_push;
        end
        // End of frame detected previously; apply metadata update now
        if (end_of_frame_w) begin
            in_frame <= 1'b0;
            meta_TDATA_out_reg <= meta_data_to_push;
        end
    end

    // Buffer the output payload and synchronize with metadata
    wire [512:0] buffered_payload_TDATA;
    wire buffered_payload_TVALID;
    wire buffered_payload_TREADY;
    
    // Run-enable for output: open after a TLAST is buffered, close when that TLAST transfers out
    reg buffered_payload_run = 1'b0;
    
    // Registered metadata behavior across a frame
    reg [31:0] meta_TDATA_out_reg = 32'b0;
    reg in_frame = 1'b0;
    
    nukv_fifogen #(
        .DATA_SIZE(512 + 1), // 512-bit payload + tlast
        .ADDR_BITS(9)
    ) payload_fifo_inst(
        .clk(clk),
        .s_axis_tvalid(tx_data_TVALID_reg),
        .s_axis_tready(),
        .s_axis_tdata(pkt_tx_TDATA_payload_reg),
        .m_axis_tvalid(buffered_payload_TVALID),
        .m_axis_tready(buffered_payload_TREADY),
        .m_axis_tdata(buffered_payload_TDATA)
    );
    
    // Handshake events for start/end of frame at the output
    wire start_of_frame_w = (buffered_payload_TVALID & buffered_payload_TREADY) & ~in_frame;
    wire end_of_frame_w   = (buffered_payload_TVALID & buffered_payload_TREADY) &  buffered_payload_TDATA[512];
    
    // Allow payload to flow; metadata pulses exactly when the TLAST beat transfers
    assign buffered_payload_TREADY = tx_data_TREADY && buffered_payload_run;
    assign pkt_tx_TDATA_payload = buffered_payload_TDATA;
    assign tx_data_TVALID = buffered_payload_TVALID & buffered_payload_TREADY;
    
    // Drive metadata outputs: meta updates at frame boundaries, align with tx_data_TVALID
    assign meta_TVALID_out = tx_data_TVALID;
    assign meta_TDATA_out  = start_of_frame_w ? meta_data_to_push : meta_TDATA_out_reg;

endmodule