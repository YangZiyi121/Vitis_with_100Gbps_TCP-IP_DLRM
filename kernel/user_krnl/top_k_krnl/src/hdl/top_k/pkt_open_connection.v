`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Description: Open-connection sender. Opens num_session TCP connections,
//              stores session IDs, then round-robins data across them.
//////////////////////////////////////////////////////////////////////////////////

module pkt_open_connection (
    input  wire                        clk,
    input  wire                        rst,

    input wire                         get_in_data,
    // Side-channel input stream from pkt_logic: {meta[31:0], payload[512:0]}
    input  wire [512+32-1 + 1: 0]      in_TDATA,
    input  wire                        in_TVALID,
    output wire                        in_TREADY,

    // TCP open-connection interface
    output reg  [47:0]                 m_axis_open_connection_TDATA,
    input  wire                        m_axis_open_connection_TREADY,
    output reg                         m_axis_open_connection_TVALID,

    // TCP open status
    input  wire                        s_axis_open_status_TVALID,
    input  wire [23:0]                 s_axis_open_status_TDATA,
    output wire                         s_axis_open_status_TREADY,

    // TCP TX status (metadata/data)
    input  wire [63:0]                 s_axis_tx_status_TDATA,
    input  wire                        s_axis_tx_status_TVALID,
    output wire                         s_axis_tx_status_TREADY,

    // Metadata channel
    output reg  [31:0]                 m_axis_tx_metadata_TDATA,
    output reg                         m_axis_tx_metadata_TVALID,
    input  wire                        m_axis_tx_metadata_TREADY,

    // Data channel
    output wire [511:0]                m_axis_tx_data_TDATA,
    output wire                        m_axis_tx_data_TVALID,
    output wire [64:0]                 m_axis_tx_data_TKEEP,
    output wire                        m_axis_tx_data_TLAST,
    input  wire                        m_axis_tx_data_TREADY,

    // Configurable target
   input  wire [31:0]                 cfg_target_ip,
   input  wire [15:0]                 cfg_target_port,

   input wire [5:0]                  num_session,

    // Indicates this module is currently handling an open-connection transfer
    output wire                        active
);
    
//  wire [5:0] num_session = 2;
// wire [31:0] cfg_target_ip = 1342;
// wire [15:0] cfg_target_port = 3000;
    
    
    
    localparam STATE_IDLE      = 3'd0;
    localparam STATE_MAP       = 3'd1;
    localparam STATE_SEND_META = 3'd2;
    localparam STATE_WAIT_STAT = 3'd3;
    localparam STATE_SEND_DATA = 3'd4;

    reg  [3:0] state;

    // Session table to store session IDs
    reg [15:0] session_table [0:63];
    reg [5:0]  session_status_count;  // How many status responses received
    reg [5:0]  requests_sent;         // How many open requests sent
    reg [5:0]  session_rr_ptr;        // Round-robin pointer for sending
    reg        sessions_ready;        // All sessions opened and ready
    reg        waiting_for_status;    // Waiting for status after sending request

    reg [15:0] current_session_id;
    reg [15:0] current_meta_data;
    reg [15:0] pending_meta_data;
    reg [15:0] pending_meta_key;
    reg [5:0]  pending_session_idx;
    reg [15:0] meta_map_key [0:63];
    reg [5:0]  map_idx;
    reg [5:0]  next_free_slot;  // Track next slot to assign for new keys

    // Internal FIFOs for meta and payload
    wire        meta_fifo_tvalid;
    reg         meta_fifo_tready;
    wire [31:0] meta_fifo_tdata;

    wire        pay_fifo_tvalid;
    reg         pay_fifo_tready;
    wire [512:0] pay_fifo_tdata;

    // Decompose input
    wire [31:0] in_meta  = in_TDATA[512+32:512+1];
    wire [512:0] in_pay  = in_TDATA[512:0];

    // Metadata FIFO: push on TLAST beat of incoming frame
    nukv_fifogen #(
        .DATA_SIZE(32),
        .ADDR_BITS(5)
    ) fifo_meta (
        .clk(clk),
        .rst(rst),
        .s_axis_tvalid(in_TVALID && in_pay[512]),
        .s_axis_tready(),
        .s_axis_tdata(in_meta),
        .m_axis_tvalid(meta_fifo_tvalid),
        .m_axis_tready(meta_fifo_tready),
        .m_axis_tdata(meta_fifo_tdata)
    );

    // Payload FIFO
    axis_data_fifo_513 fifo_payload (
      .s_axis_aresetn(~rst),
      .s_axis_aclk(clk),
      .s_axis_tvalid(in_TVALID),
      .s_axis_tready(in_TREADY),
      .s_axis_tdata(in_pay),
      .m_axis_tvalid(pay_fifo_tvalid),
      .m_axis_tready(pay_fifo_tready),
      .m_axis_tdata(pay_fifo_tdata)
    );

    // Data channel mapping
    assign m_axis_tx_data_TDATA = (state == STATE_SEND_DATA) ? pay_fifo_tdata[511:0] : 512'd0;
    assign m_axis_tx_data_TKEEP = (state == STATE_SEND_DATA) ? 65'hFFFFFFFFFFFFFFFF : 65'd0;
    assign m_axis_tx_data_TLAST = (state == STATE_SEND_DATA) ? pay_fifo_tdata[512] : 1'b0;
    assign m_axis_tx_data_TVALID = (state == STATE_SEND_DATA) ? (pay_fifo_tvalid && pay_fifo_tready) : 1'b0;

    // Status FIFO
    wire        status_tx_TVALID;
    reg         status_tx_TREADY;
    wire        status_tx_TDATA;

    nukv_fifogen #(
        .DATA_SIZE(1),
        .ADDR_BITS(8)
    ) fifo_status (
        .clk(clk),
        .rst(rst),
        .s_axis_tvalid(s_axis_tx_status_TVALID),
        .s_axis_tready(s_axis_tx_status_TREADY),
        .s_axis_tdata(s_axis_tx_status_TDATA[63:63]),
        .m_axis_tvalid(status_tx_TVALID),
        .m_axis_tready(status_tx_TREADY),
        .m_axis_tdata(status_tx_TDATA)
    );

    // Always ready to accept open-status from TCP stack
    assign s_axis_open_status_TREADY = 1'b1;

    // Activity tracking
    reg active_r;
    assign active = active_r;
    reg start_open_connection;

    wire [5:0] session_rr_ptr_next = (session_rr_ptr == (num_session - 1'b1)) ? 6'd0 : (session_rr_ptr + 1'b1);

    always @(posedge clk) begin
        if (rst) begin
            state <= STATE_IDLE;
            m_axis_open_connection_TVALID <= 1'b0;
            m_axis_open_connection_TDATA  <= 48'd0;
            m_axis_tx_metadata_TVALID <= 1'b0;
            m_axis_tx_metadata_TDATA  <= 32'd0;
            status_tx_TREADY <= 1'b0;
            meta_fifo_tready <= 1'b0;
            pay_fifo_tready  <= 1'b0;
            active_r <= 1'b0;
            session_status_count <= 6'd0;
            requests_sent <= 6'd0;
            session_rr_ptr <= 6'd0;
            sessions_ready <= 1'b0;
            waiting_for_status <= 1'b0;
            start_open_connection <= 1'b0;
            current_session_id <= 16'd0;
            current_meta_data <= 16'd0;
            pending_meta_data <= 16'd0;
            pending_meta_key <= 16'd0;
            pending_session_idx <= 6'd0;
            map_idx <= 6'd0;
            next_free_slot <= 6'd0;
        end else begin
            // Default: clear ready signals?
            status_tx_TREADY <= 1'b0;
            meta_fifo_tready <= 1'b0;
            pay_fifo_tready  <= 1'b0;
            
            // Start opening connections when get_in_data goes high
            if (get_in_data) begin
                start_open_connection <= 1'b1;
            end
            
            // Open connection logic: send request ? wait for status ? send next request
            if (start_open_connection && !sessions_ready) begin
                // Send new request only if not waiting for status and haven't sent all requests yet
                if (!m_axis_open_connection_TVALID && !waiting_for_status && requests_sent < num_session) begin
                    m_axis_open_connection_TVALID <= 1'b1;
                    m_axis_open_connection_TDATA  <= {cfg_target_port + requests_sent, cfg_target_ip};
                end 
                // Request accepted by TCP stack
                else if (m_axis_open_connection_TVALID && m_axis_open_connection_TREADY) begin
                    m_axis_open_connection_TVALID <= 1'b0;
                    requests_sent <= requests_sent + 1'b1;
                    waiting_for_status <= 1'b1;  // Now wait for status before sending next
                end
            end

            // Store session IDs from open-status responses
            if (s_axis_open_status_TVALID && !sessions_ready && waiting_for_status) begin
                waiting_for_status <= 1'b0; // allow the next request to be issued

                if (s_axis_open_status_TDATA[16] == 1'b1) begin
                    // Success: record session ID at current count
                    session_table[session_status_count] <= s_axis_open_status_TDATA[15:0];
                    session_status_count <= session_status_count + 1'b1;

                    if (session_status_count + 1'b1 == num_session) begin
                        sessions_ready <= 1'b1;
                    end
                end else begin
                    // Failure: reissue the request by rolling requests_sent back
                    if (requests_sent != 0)
                        requests_sent <= requests_sent - 1'b1;
                end
            end

            // State machine for sending data
            case (state)
                STATE_IDLE: begin
                    m_axis_tx_metadata_TVALID <= 1'b0;
                    active_r <= 1'b0;

                    if (sessions_ready && meta_fifo_tvalid) begin
                        pending_meta_data   <= meta_fifo_tdata[31:16];
                        pending_meta_key    <= meta_fifo_tdata[15:0];
                        pending_session_idx <= session_rr_ptr;
                        session_rr_ptr <= session_rr_ptr_next;
                        map_idx <= 6'd0;
                        state <= STATE_MAP;
                    end else begin
                        meta_fifo_tready <= 1'b0;
                    end
                end

                STATE_MAP: begin
                    m_axis_tx_metadata_TVALID <= 1'b0;
                    active_r <= 1'b0;
                    if (map_idx < next_free_slot) begin
                        // Check if this key already exists in assigned slots
                        if (meta_map_key[map_idx] == pending_meta_key) begin
                            // Found existing mapping - reuse this session
                            pending_session_idx <= map_idx;
                            current_meta_data   <= pending_meta_data;
                            current_session_id  <= session_table[map_idx];
                            map_idx <= 6'd0;
                            state <= STATE_SEND_META;
                        end else begin
                            // Keep searching
                            map_idx <= map_idx + 1'b1;
                        end
                    end else begin
                        // No match found - assign to next free slot (if available)
                        if (next_free_slot < session_status_count) begin
                            // Use next sequential slot
                            meta_map_key[next_free_slot] <= pending_meta_key;
                            pending_session_idx <= next_free_slot;
                            current_meta_data   <= pending_meta_data;
                            current_session_id  <= session_table[next_free_slot];
                            next_free_slot <= next_free_slot + 1'b1;
                            state = STATE_SEND_META;
                        end else begin
                            // All slots filled - use modulo but DON'T overwrite meta_map_key
                            // Just use the session, don't update the mapping
                            pending_session_idx <= pending_meta_key[15:0] % session_status_count;
                            current_meta_data   <= pending_meta_data;
                            current_session_id  <= session_table[pending_session_idx];
                            map_idx <= 6'd0;
                            state <= STATE_SEND_META;
                        end
                    end
                end

                STATE_SEND_META: begin
                    active_r <= 1'b1;
                    if (m_axis_tx_metadata_TVALID && m_axis_tx_metadata_TREADY) begin
                        m_axis_tx_metadata_TVALID <= 1'b0;
                        meta_fifo_tready <= 1'b0;
                        state <= STATE_WAIT_STAT;
                    end else begin
                        if (meta_fifo_tvalid == 1'b1) begin
                            m_axis_tx_metadata_TVALID <= 1'b1;
                            m_axis_tx_metadata_TDATA <= {current_meta_data, current_session_id};
                            meta_fifo_tready <= 1'b1;
                        end else begin
                            m_axis_tx_metadata_TVALID <= 1'b0;
                        end
                    end
                    
                end

                STATE_WAIT_STAT: begin
                    active_r <= 1'b1;
                    m_axis_tx_metadata_TVALID <= 1'b0;
                   if (status_tx_TVALID == 1'b1 && status_tx_TREADY == 1'b1) begin
                        if (status_tx_TDATA == 1'b0) begin
                            status_tx_TREADY <= 1'b0;
                            state <= STATE_SEND_DATA;
                        end else begin
                            status_tx_TREADY <= 1'b0;
                            state <= STATE_WAIT_STAT;
                        end
                    end else if (status_tx_TVALID == 1'b1) begin
                        status_tx_TREADY <= 1'b1;
                    end
                end

                STATE_SEND_DATA: begin
                    active_r <= 1'b1;
                    if (m_axis_tx_data_TVALID && m_axis_tx_data_TREADY && m_axis_tx_data_TLAST == 1'b1) begin
                        pay_fifo_tready <= 1'b0;
                        state <= STATE_IDLE;
                    end else begin
                        if (pay_fifo_tvalid == 1'b1) begin
                            pay_fifo_tready <= 1'b1;
                            if (pay_fifo_tdata[512] == 1'b1) begin
                                pay_fifo_tready <= 1'b0;
                            end
                        end else begin
                            pay_fifo_tready <= 1'b0;
                        end
                    end
                end

                default: begin
                    state <= STATE_IDLE;
                    active_r <= 1'b0;
                end
            endcase
        end
    end

endmodule

