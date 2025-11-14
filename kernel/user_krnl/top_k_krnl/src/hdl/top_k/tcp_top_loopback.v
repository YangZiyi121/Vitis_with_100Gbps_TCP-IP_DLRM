//---------------------------------------------------------------------------
//--  Copyright 2015 - 2017 Systems Group, ETH Zurich
//--
//--  This hardware module is free software: you can redistribute it and/or
//--  modify it under the terms of the GNU General Public License as published
//--  by the Free Software Foundation, either version 3 of the License, or
//--  (at your option) any later version.
//--
//--  This program is distributed in the hope that it will be useful,
//--  but WITHOUT ANY WARRANTY; without even the implied warranty of
//--  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//--  GNU General Public License for more details.
//--
//--  You should have received a copy of the GNU General Public License
//--  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//---------------------------------------------------------------------------


module tcp_top_loopback #(parameter IS_SIM = 0)
    (input wire aclk,
     input wire aresetn,
     // Open-connection interface to TCP stack
     output wire	 m_axis_open_connection_TVALID,
     input wire 	 m_axis_open_connection_TREADY,
     output wire[47:0] m_axis_open_connection_TDATA,
     input wire 	 s_axis_open_status_TVALID,
     output wire s_axis_open_status_TREADY,
     input wire[23:0] 	 s_axis_open_status_TDATA,
     output wire 	 m_axis_close_connection_TVALID,
     input wire m_axis_close_connection_TREADY,
     output wire [15:0] m_axis_close_connection_TDATA,
     output wire 	 m_axis_listen_port_TVALID,
     input wire m_axis_listen_port_TREADY,
     output wire [15:0] m_axis_listen_port_TDATA,
     input wire 	 s_axis_listen_port_status_TVALID,
     output wire s_axis_listen_port_status_TREADY,
     input wire [7:0] 	 s_axis_listen_port_status_TDATA,
     input wire 	 s_axis_notifications_TVALID,
     output wire s_axis_notifications_TREADY,
     input wire [87:0] 	 s_axis_notifications_TDATA,
     output wire m_axis_read_package_TVALID,
     input wire m_axis_read_package_TREADY,
     output wire [31:0] m_axis_read_package_TDATA,
     output wire m_axis_tx_data_TVALID,
     input wire m_axis_tx_data_TREADY,
     output wire [511:0] m_axis_tx_data_TDATA,
     output wire [64:0] 	 m_axis_tx_data_TKEEP,
     output wire m_axis_tx_data_TLAST,
     output wire m_axis_tx_metadata_TVALID,              //for handshake logic
     input wire m_axis_tx_metadata_TREADY,
     output wire [31:0] m_axis_tx_metadata_TDATA,         //for handshake logic
     input wire s_axis_tx_status_TVALID,
     output wire s_axis_tx_status_TREADY,
     input wire [63:0] 	 s_axis_tx_status_TDATA,
     input wire 	 s_axis_rx_data_TVALID,
     output wire s_axis_rx_data_TREADY,
     input wire [511:0] 	 s_axis_rx_data_TDATA,
     input wire [63:0] 	 s_axis_rx_data_TKEEP,
     input wire [0:0] 	 s_axis_rx_data_TLAST,
     input wire 	 s_axis_rx_metadata_TVALID,
     output wire 	 s_axis_rx_metadata_TREADY,
     input wire [15:0] 	 s_axis_rx_metadata_TDATA,
     // New configurable target settings from host
     input wire [31:0] cfg_target_ip,
     input wire [15:0] cfg_target_port,
     input wire [5:0] num_session
     );

    assign m_axis_close_connection_TVALID   = 0;
    assign s_axis_listen_port_status_TREADY = 1;
    assign s_axis_rx_metadata_TREADY        = 1;
    assign s_axis_tx_status_TREADY          = 1;


    (* mark_debug = "true" *) reg 					    port_opened;
    (* mark_debug = "true" *) reg 					    axis_listen_port_valid;
    (* mark_debug = "true" *) reg [15:0] 				    axis_listen_port_data;
    reg 					    reset;

    //(* mark_debug = "true" *) wire[511:0] maxis_tx_data;
    //(* mark_debug = "true" *) wire maxis_tx_last;
    //(* mark_debug = "true" *) wire maxis_tx_ready;c
    //(* mark_debug = "true" *) wire maxis_tx_valid;

    //(* mark_debug = "true" *) wire[15:0] maxis_meta_data;
    //(* mark_debug = "true" *) wire maxis_meta_ready;
    //(* mark_debug = "true" *) wire maxis_meta_valid;


    reg [15:0] myClock;

    wire clk;

    assign clk = aclk;


    assign m_axis_listen_port_TDATA  = axis_listen_port_data;
    assign m_axis_listen_port_TVALID = axis_listen_port_valid;


    //open up server port (2888)
    always @(posedge clk)
    begin
        reset <= !aresetn;

        if (aresetn == 0) begin
            port_opened            <= 1'b0;
            axis_listen_port_valid <= 1'b0;
            axis_listen_port_data  <= 0;
            myClock                <= 0;
        end
        else begin
            axis_listen_port_valid <= 1'b0;

            //try every half millisecond
            if (myClock[15] == 1'b1 && port_opened == 0 && m_axis_listen_port_TREADY == 1) begin
                axis_listen_port_valid <= 1'b1;
                axis_listen_port_data <= 16'h0B48; //port = 2888
                port_opened <= 1;
            end


            myClock <= myClock+1;
        end
    end

    wire [512+88-1 + 1 : 0] pkt_TDATA; //+tlast
    //wire [512+32-1 : 0] pkt_new_TDATA;
    wire pkt_TVALID;
    wire pkt_TREADY;

    pkt_receiver pkt_receiver_inst(
        .clk(clk),
        .rst(reset),
        .s_axis_notifications_TDATA(s_axis_notifications_TDATA),
        .s_axis_notifications_TVALID(s_axis_notifications_TVALID),
        .s_axis_notifications_TREADY(s_axis_notifications_TREADY),
        .s_axis_rx_data_TDATA({s_axis_rx_data_TLAST, s_axis_rx_data_TDATA}),
        .s_axis_rx_data_TVALID(s_axis_rx_data_TVALID),
        .s_axis_rx_data_TREADY(s_axis_rx_data_TREADY),
        .m_axis_read_package_TDATA(m_axis_read_package_TDATA),
        .m_axis_read_package_TVALID(m_axis_read_package_TVALID),
        .m_axis_read_package_TREADY(m_axis_read_package_TREADY),
        .pkt_tx_TDATA(pkt_TDATA), //meta_data + payload 88 + 512
        .pkt_tx_TVALID(pkt_TVALID),
        .pkt_tx_TREADY(pkt_TREADY)
    );


    wire [512+32-1 + 1: 0] pkt_TDATA_int;
    wire pkt_TVALID_int;
    wire pkt_TREADY_int;
    
    
    pkt_logic pkt_logic_inst(
        .clk(clk),
        .rst(reset),
        .pkt_rx_TDATA(pkt_TDATA),
        .pkt_rx_TVALID(pkt_TVALID),
        .pkt_rx_TREADY(pkt_TREADY),
        .pkt_tx_TDATA(pkt_TDATA_int),
        .pkt_tx_TVALID(pkt_TVALID_int),
        .pkt_tx_TREADY(pkt_TREADY_int)
    );
    

    // Normal sender -> drive intermediate wires for muxing (commented out - pkt_sender not used)
    // wire [31:0] norm_tx_meta_tdata;
    // wire        norm_tx_meta_tvalid;
    // wire [511:0] norm_tx_data_tdata;
    // wire        norm_tx_data_tvalid;
    // wire [64:0] norm_tx_data_tkeep;
    // wire        norm_tx_data_tlast;

    // Demux pkt_logic output to either normal pkt_sender or pkt_open_connection
    // (pkt_sender is commented out, so only oc_side is used)
    // wire [512+32-1 + 1: 0] norm_side_tdata;
    // wire                    norm_side_tvalid;
    // wire                    norm_side_tready;
    wire [512+32-1 + 1: 0] oc_side_tdata;
    wire                    oc_side_tvalid;
    wire                    oc_side_tready;

    // Extract payload/meta for condition
    // wire [512:0] mux_pay  = pkt_TDATA_int[512:0];
    // wire [31:0]  mux_meta = pkt_TDATA_int[512+32:512+1];
    // Detect configuration line and workload exclusion
    // wire oc_condition = (mux_pay[447:0] == 448'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) &&
    //                     (mux_pay[499:496] != (16'd0 || 16'd1 || 16'd3 || 16'd5)) &&
    //                     pkt_TVALID_int;
    // Hold selection until TLAST on the oc path
    // reg oc_route_active = 1'b0;
    // always @(posedge clk) begin
    //     if (reset) begin
    //         oc_route_active <= 1'b0;
    //     end else begin
    //         if (!oc_route_active && oc_condition) begin
    //             oc_route_active <= 1'b1;
    //         end else if (oc_route_active && oc_side_tvalid && oc_side_tready && oc_side_tdata[512]) begin
    //             oc_route_active <= 1'b0;
    //         end
    //     end
    // end
    // wire oc_select = oc_condition || oc_route_active;
    
    // Always route all packets to pkt_open_connection (pkt_sender is commented out)
    wire oc_select = 1'b1;

    // Drive demuxed streams - all packets go to oc_side
    assign oc_side_tdata  = pkt_TDATA_int;
    assign oc_side_tvalid = pkt_TVALID_int;
    // assign norm_side_tdata  = pkt_TDATA_int;
    // assign norm_side_tvalid = oc_select ? 1'b0 : pkt_TVALID_int;
    assign pkt_TREADY_int = oc_side_tready;

    // pkt_sender commented out - all packets now routed to pkt_open_connection
    // pkt_sender pkt_sender_inst(
    //     .clk(clk),
    //     .rst(reset),
    //     .pkt_rx_TDATA(norm_side_tdata), //metadata + tlast + tdata
    //     .pkt_rx_TVALID(norm_side_tvalid),
    //     .pkt_rx_TREADY(norm_side_tready),
    //     .s_axis_tx_status_TDATA(s_axis_tx_status_TDATA),
    //     .s_axis_tx_status_TVALID(s_axis_tx_status_TVALID),
    //     .s_axis_tx_status_TREADY(s_axis_tx_status_TREADY),
    //     .m_axis_tx_metadata_TDATA(norm_tx_meta_tdata),
    //     .m_axis_tx_metadata_TVALID(norm_tx_meta_tvalid),
    //     .m_axis_tx_metadata_TREADY(m_axis_tx_metadata_TREADY),
    //     .m_axis_tx_data_TDATA(norm_tx_data_tdata),
    //     .m_axis_tx_data_TVALID(norm_tx_data_tvalid),
    //     .m_axis_tx_data_TKEEP(norm_tx_data_tkeep),
    //     .m_axis_tx_data_TLAST(norm_tx_data_tlast),
    //     .m_axis_tx_data_TREADY(m_axis_tx_data_TREADY)
    // );

    // Open-connection sender
    wire oc_active;
    // Simple config: can be parameterized or tied from host register map
//    wire [31:0] cfg_target_ip   = 32'hAC180002; // 172.24.0.2 example
//    wire [15:0] cfg_target_port = 16'd5001;

    wire [31:0] oc_tx_meta_tdata;
    wire        oc_tx_meta_tvalid;
    wire [511:0] oc_tx_data_tdata;
    wire        oc_tx_data_tvalid;
    wire [64:0] oc_tx_data_tkeep;
    wire        oc_tx_data_tlast;

    pkt_open_connection pkt_open_connection_inst(
        .clk(clk),
        .rst(reset),
        .get_in_data(s_axis_rx_data_TVALID),
        .in_TDATA(oc_side_tdata),
        .in_TVALID(oc_side_tvalid),
        .in_TREADY(oc_side_tready),
        .m_axis_open_connection_TDATA(m_axis_open_connection_TDATA),
        .m_axis_open_connection_TREADY(m_axis_open_connection_TREADY),
        .m_axis_open_connection_TVALID(m_axis_open_connection_TVALID),
        .s_axis_open_status_TVALID(s_axis_open_status_TVALID),
        .s_axis_open_status_TREADY(s_axis_open_status_TREADY),
        .s_axis_open_status_TDATA(s_axis_open_status_TDATA),
        .s_axis_tx_status_TDATA(s_axis_tx_status_TDATA),
        .s_axis_tx_status_TVALID(s_axis_tx_status_TVALID),
        .s_axis_tx_status_TREADY(),
        .m_axis_tx_metadata_TDATA(oc_tx_meta_tdata),
        .m_axis_tx_metadata_TVALID(oc_tx_meta_tvalid),
        .m_axis_tx_metadata_TREADY(m_axis_tx_metadata_TREADY),
        .m_axis_tx_data_TDATA(oc_tx_data_tdata),
        .m_axis_tx_data_TVALID(oc_tx_data_tvalid),
        .m_axis_tx_data_TKEEP(oc_tx_data_tkeep),
        .m_axis_tx_data_TLAST(oc_tx_data_tlast),
        .m_axis_tx_data_TREADY(m_axis_tx_data_TREADY),
        .cfg_target_ip(cfg_target_ip),
        .cfg_target_port(cfg_target_port),
        .num_session(num_session),
        .active(oc_active)
    );
    // All packets now routed to pkt_open_connection - directly connect oc_* signals
    assign m_axis_tx_metadata_TDATA  = oc_tx_meta_tdata;
    assign m_axis_tx_metadata_TVALID = oc_tx_meta_tvalid;
    assign m_axis_tx_data_TDATA      = oc_tx_data_tdata;
    assign m_axis_tx_data_TVALID     = oc_tx_data_tvalid;
    assign m_axis_tx_data_TKEEP      = oc_tx_data_tkeep;
    assign m_axis_tx_data_TLAST      = oc_tx_data_tlast;

endmodule

