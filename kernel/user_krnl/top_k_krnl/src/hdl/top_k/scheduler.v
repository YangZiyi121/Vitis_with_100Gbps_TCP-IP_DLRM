`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 08.08.2023 15:50:27
// Design Name: 
// Module Name: schedular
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


 module scheduler 
 #(QUEUE_NUM = 4, TDATA_SIZE = 512 + 32 + WORKLOAD_SIZE + PACKET_SIZE + 1, CONN_ID = 16, WORKLOAD_SIZE = 16,PACKET_SIZE = 32, META_SIZE = 16,
    ECHO  = 0, TOP_K = 1, MM = 2, LOG = 3, CRYPTO = 4, NORM = 5)
 (
     input wire clk,
     input wire [TDATA_SIZE - 1: 0] rx_TDATA, // {packet_size, tx_selection,  rx_TDATA}
     input wire rx_TVALID,
     output reg rx_TREADY,
     output wire [512 + 16 + 32 :0] tx_TDATA, // {32-bit ConnID, 16-bit Workload_type. 512+1 payload}
     output wire tx_TVALID,
     input wire tx_TREADY
     );
     //for debug
     wire [31:0] metadata;
     assign metadata =  tx_TDATA[512+32: 512 + 1];
     
     
     //Normal queues input
     reg  [1 + 512 + 32 + 16: 0] input_TDATA [QUEUE_NUM - 1: 0]; //last of message + tdata + meta
     reg  [QUEUE_NUM - 1: 0] input_TVALID;
     wire [QUEUE_NUM - 1: 0] input_TREADY; 
     
     //Single-packet queue input
     reg  [1 + 512 + 32 + 16: 0] input_TDATA_single;
     reg  input_TVALID_single;
     wire  input_TREADY_single; 
     
     //Normal queues output
     //wire [71 * 8 - 1: 0] output_TDATA [QUEUE_NUM - 1: 0];
     wire [1 + 512 + 32 + 16: 0] output_TDATA [QUEUE_NUM - 1: 0];
     wire [QUEUE_NUM - 1: 0] output_TVALID;
     reg [QUEUE_NUM - 1: 0] output_TREADY;
     reg  [7:0] credits [QUEUE_NUM - 1: 0];
     reg [7:0] output_deduct_credits [QUEUE_NUM - 1: 0];
     
     //Single-packet queue output
     wire [1 + 512 + 32 + 16: 0] output_TDATA_single;
     wire output_TVALID_single;
     reg output_TREADY_single_FIFO;
     
     //meta_reg
     reg  [WORKLOAD_SIZE + CONN_ID - 1: 0] input_META [QUEUE_NUM - 1: 0];
     reg  [WORKLOAD_SIZE + CONN_ID - 1: 0] input_META_single;

     //input signals
     reg [31:0] counter [QUEUE_NUM - 1: 0];
     reg [31:0] counter_inst [QUEUE_NUM - 1: 0];

     // output selection control
     reg [QUEUE_NUM - 1: 0] output_TREADY_sel;
     reg output_TREADY_single = 0;

     // module-level loop temps (avoid declaring in blocks)
     integer map_i;
     integer initial_i;
     integer queue;
     integer m;
     integer alloc_i;
     integer clr_i;
     integer output_queue;
     integer active_idx;
     integer idx;
     integer step;
     integer found_next;
     integer next_idx;
     integer keep_i;
     integer hold_i;
     integer choose_i;
     integer chosen;
     integer set_i;
     reg matched_any;
     reg allocated;
        
     
    always @(posedge clk) begin
        // Map selected output TREADY signals to FIFO TREADYs
        for (map_i = 0; map_i < QUEUE_NUM; map_i = map_i + 1) begin
            output_TREADY[map_i] <= output_TREADY_sel[map_i];
        end
        output_TREADY_single_FIFO <= output_TREADY_single;
    end
   

    // Per-queue input FIFOs
    genvar gi;
    generate
        for (gi = 0; gi < QUEUE_NUM; gi = gi + 1) begin : GEN_INPUT_FIFO
            axis_data_fifo_0 fifo_inst(
              .s_axis_aresetn(1'b1),
              .s_axis_aclk(clk),
              .s_axis_tvalid(input_TVALID[gi]),
              .s_axis_tready(input_TREADY[gi]),
              .s_axis_tdata({7'b0, input_TDATA[gi]}),
              .m_axis_tvalid(output_TVALID[gi]),
              .m_axis_tready(output_TREADY[gi]),
              .m_axis_tdata(output_TDATA[gi])
            );
        end
    endgenerate

    // Single-packet FIFO
    axis_data_fifo_1 fifo_inst_single(
      .s_axis_aresetn(1'b1),
      .s_axis_aclk(clk),
      .s_axis_tvalid(input_TVALID_single),
      .s_axis_tready(input_TREADY_single),
      .s_axis_tdata({7'b0, input_TDATA_single}),
      .m_axis_tvalid(output_TVALID_single),
      .m_axis_tready(output_TREADY_single_FIFO),
      .m_axis_tdata(output_TDATA_single)
    );

    //initialize all virtual queues and credits
    initial begin
        output_TREADY_sel = {QUEUE_NUM{1'b0}};
        for (initial_i = 0; initial_i < QUEUE_NUM; initial_i = initial_i + 1) begin
            credits[initial_i] = 8'b0;
            output_deduct_credits[initial_i] = 8'b0;
            input_META[initial_i] = {(WORKLOAD_SIZE + CONN_ID){1'b1}}; // all ones
            counter[initial_i] = 32'b0;
            counter_inst[initial_i] = 32'b0;
        end
        input_META_single = {(WORKLOAD_SIZE + CONN_ID){1'b1}};
    end
        
    
    always @(posedge clk) begin
        /*credits clear logic*/
       for (queue = 0; queue < QUEUE_NUM; queue = queue + 1) begin
            if (credits[queue] == output_deduct_credits[queue]) begin
                credits[queue] = 8'b0000;
            end
       end
       if(rx_TVALID == 1 && rx_TREADY == 1)begin                     
            //matches the meta
            
            //The single packet situation, concatenating the first one          
            if(rx_TDATA[512 + CONN_ID: 512 + 1] == input_META_single[CONN_ID - 1:0] && input_TREADY_single == 1) begin
                input_TVALID_single = rx_TVALID;
                input_TDATA_single = {1'b0, input_META_single[31:16],rx_TDATA[512 + 32: 0]}; //{message_end (1-bit), workload_type (16-bit), meta_data (32-bit),tlast(1-bit), payload (512_bit)}
                rx_TREADY = 1'b1;
                if(input_TDATA_single[512] == 1) begin //the last of the packet
                   input_TDATA_single[512+32+16+1] = 1'b1; //the last of the message, always the last
                   input_META_single = {(WORKLOAD_SIZE + CONN_ID){1'b1}};
                end               
            end
            
            //The multi-packet situations (match existing metas)
            else begin : MATCH_EXISTING
                matched_any = 1'b0;
                for (m = 0; m < QUEUE_NUM; m = m + 1) begin
                    if (!matched_any && (rx_TDATA[512 + CONN_ID: 512 + 1] == input_META[m][CONN_ID - 1:0]) && (input_TREADY[m] == 1)) begin
                        input_TVALID[m] = rx_TVALID;
                        input_TDATA[m] = {1'b0, input_META[m][31:16],rx_TDATA[512 + 32: 0]};
                        rx_TREADY = 1'b1;
                        if(input_TDATA[m][512] == 1) begin //the last of the packet
                            counter_inst[m] = counter_inst[m] + rx_TDATA[512 + META_SIZE + CONN_ID: 512+ CONN_ID + 1]; 
                            if(counter_inst[m] == counter[m]) begin //the last of the multi-packet, reset_everything
                                credits[m] = credits[m] + 1;
                                input_META[m] = {(WORKLOAD_SIZE + CONN_ID){1'b1}};
                                counter_inst[m] = 0;
                                counter[m] = 0;
                                input_TDATA[m][512+32+16+1] = 1'b1; //the last of the message
                            end
                            else begin   //not the last of multi-packet
                                input_TDATA[m][512+32+16+1] = 1'b0; //assemble these packets
                                //Get the middle last removed, only have last signal when sending
                                input_TDATA[m][512] = 1'b0;
                            end
                        end
                        matched_any = 1'b1; // ensure only one queue is selected
                    end
                end
                if (!matched_any) begin
                    //does not match the meta, the first dataline of the session    
                    if ((input_META_single == {(WORKLOAD_SIZE + CONN_ID){1'b1}}) && (rx_TDATA[TDATA_SIZE - 1: TDATA_SIZE - PACKET_SIZE] == rx_TDATA[512 + META_SIZE + CONN_ID: 512+ CONN_ID + 1])) begin        
                        input_TVALID_single = rx_TVALID;
                        input_TDATA_single = {1'b0, rx_TDATA[512 + 32 + 16: 0]};
                        input_META_single = {rx_TDATA[512 + 32 + WORKLOAD_SIZE: 512 + 1 + 32], rx_TDATA[512 + CONN_ID: 512 + 1]};
                        rx_TREADY = 1'b1;
                    end else begin
                        allocated = 1'b0;
                        for (alloc_i = 0; alloc_i < QUEUE_NUM; alloc_i = alloc_i + 1) begin
                            if (!allocated && (input_META[alloc_i] == {(WORKLOAD_SIZE + CONN_ID){1'b1}}) && (rx_TDATA[TDATA_SIZE - 1: TDATA_SIZE - PACKET_SIZE] != rx_TDATA[512 + META_SIZE + CONN_ID: 512+ CONN_ID + 1])) begin        
                                input_TVALID[alloc_i] = rx_TVALID;
                                input_TDATA[alloc_i] = {1'b0, rx_TDATA[512 + 32 + 16: 0]};
                                input_META[alloc_i] = {rx_TDATA[512 + 32 + WORKLOAD_SIZE: 512 + 1 + 32], rx_TDATA[512 + CONN_ID: 512 + 1]};
                                counter[alloc_i] = rx_TDATA[TDATA_SIZE - 1: TDATA_SIZE - PACKET_SIZE];
                                counter_inst[alloc_i] = 0;
                                rx_TREADY = 1'b1;
                                allocated = 1'b1;
                            end 
                        end
                        if (!allocated) begin
                            //No queue is avaliable 
                            rx_TREADY = 1'b0;
                        end
                    end
                end
            end
        end
        //NO data input
        else begin
            rx_TREADY = 1'b1;
            input_TVALID_single = 1'b0;
            for (clr_i = 0; clr_i < QUEUE_NUM; clr_i = clr_i + 1) begin
                input_TVALID[clr_i] = 1'b0;
            end
        end
    end
    
// output queue
        // Pipeline between scheduler output and output FIFO to improve timing
        wire [568-1:0] output_tdata_pip;
        wire output_tvalid_pip;
        wire output_tready_pip;

        axis_pipeline_register #(
          .DATA_WIDTH(568),  // {7'b0, output_queue_tdata} is 7 + (512+32+16+1) = 568
          .USER_ENABLE(0),
          .LENGTH(10),
          .LAST_ENABLE(0)
        ) axis_pipeline_sched_inst(
          .clk(clk),
          .rst(1'b0),
          .s_axis_tdata({7'b0, output_queue_tdata}),
          .s_axis_tvalid(output_queue_tvalid_FIFO),
          .s_axis_tready(output_tready_pip),
          .m_axis_tdata(output_tdata_pip),
          .m_axis_tvalid(output_tvalid_pip),
          .m_axis_tready(1'b1)
        );

        axis_data_fifo_0 fifo_inst_output(
          .s_axis_aresetn(1'b1),
          .s_axis_aclk(clk),
          .s_axis_tvalid(output_tvalid_pip),
          .s_axis_tready(),
          .s_axis_tdata(output_tdata_pip),
          .m_axis_tvalid(tx_TVALID),
          .m_axis_tready(tx_TREADY),
          .m_axis_tdata(tx_TDATA)
        );
    
    
    
    //output signal
    reg [512 + 32 + 16 :0] output_queue_tdata; // {16-bit ConnID, 16-bit Workload_type. 32-bit payload_size, 512+1 payload}
    wire output_queue_tvalid_FIFO;
    reg output_queue_tvalid;
    reg [7:0] output_queue_number = 8'hFF;
  
   
    
   
    assign output_queue_tvalid_FIFO = output_queue_tvalid;
    
    always @* begin
       if (output_queue_number < QUEUE_NUM) begin
            output_queue_tvalid = output_TVALID[output_queue_number] && output_TREADY_sel[output_queue_number];
            output_queue_tdata = output_TDATA[output_queue_number][512 + 32 + 16 :0];
       end else if (output_queue_number == QUEUE_NUM) begin
            output_queue_tvalid = output_TVALID_single && output_TREADY_single_FIFO;
            output_queue_tdata = output_TDATA_single[512 + 32 + 16 :0];
       end else begin
            output_queue_tvalid = 0;
            output_queue_tdata = 0;
       end
    end

    always @(posedge clk) begin
        //output credits clear and update
       for (output_queue = 0; output_queue < QUEUE_NUM; output_queue = output_queue + 1) begin
            if (credits[output_queue] == output_deduct_credits[output_queue]) begin
                output_deduct_credits[output_queue] = 8'b0000;
            end
       end
       
       //single-packet queue output has priority
        if(output_TVALID_single == 1'b1) begin
            output_queue_number = QUEUE_NUM;
            output_TREADY_sel = {QUEUE_NUM{1'b0}};
            output_TREADY_single = 1;
        end
       
       //Other normal queues situations
       else begin
            output_TREADY_single = 0; //clear the TREADY_single, since the single packet queue is not going to be output
            
            // Determine active queue (one that currently has TREADY asserted and still has credits)
            active_idx = -1;
            for (idx = 0; idx < QUEUE_NUM; idx = idx + 1) begin
                if (output_TREADY_sel[idx] == 1'b1 && (credits[idx] > output_deduct_credits[idx])) begin
                    active_idx = idx;
                end
            end
            
            if (active_idx != -1) begin
                if (output_TVALID[active_idx]  == 1) begin
                    output_queue_number = active_idx[7:0];
                    if(output_TDATA[active_idx][512+32+16+1] == 1 && output_TVALID[active_idx] == 1) begin //The last dataline in the last packet of the request
                        output_TREADY_sel[active_idx] = 1'b0;     //This queue need to be shifted
                        output_deduct_credits[active_idx] =  output_deduct_credits[active_idx] + 1; //decuct the credit
                        // find next ready queue in round-robin order
                        found_next = 0;
                        for (step = 1; step <= QUEUE_NUM; step = step + 1) begin
                            next_idx = active_idx + step;
                            if (next_idx >= QUEUE_NUM) next_idx = next_idx - QUEUE_NUM;
                            if (!found_next && (output_TVALID[next_idx] == 1) && (credits[next_idx] > output_deduct_credits[next_idx])) begin
                                output_TREADY_sel[next_idx] = 1'b1;
                                found_next = 1;
                            end
                        end
                        if (!found_next) begin
                            if(output_TVALID_single == 1'b1) begin  // single queue is ready to be output
                               output_TREADY_single = 1'b1;
                            end else if ((output_TVALID[active_idx] == 1) && (credits[active_idx] > output_deduct_credits[active_idx])) begin
                               output_TREADY_sel[active_idx] = 1'b1;
                            end
                        end
                    end else begin //Have packet to pull, but not fully pulled, keep pulling
                        output_TREADY_single = 0;
                        for (keep_i = 0; keep_i < QUEUE_NUM; keep_i = keep_i + 1) begin
                            output_TREADY_sel[keep_i] = (keep_i == active_idx);
                        end
                    end
                end else begin // active queue but not valid yet, keep pulling
                    output_TREADY_single = 0;
                    for (hold_i = 0; hold_i < QUEUE_NUM; hold_i = hold_i + 1) begin
                        output_TREADY_sel[hold_i] = (hold_i == active_idx);
                    end
                end
            end else begin  //shift TREADY when no queue is ready
               chosen = -1;
               for (choose_i = 0; choose_i < QUEUE_NUM; choose_i = choose_i + 1) begin
                    if (chosen == -1 && (credits[choose_i] > output_deduct_credits[choose_i])) begin
                        chosen = choose_i;
                    end
               end
               if (chosen != -1) begin
                    for (set_i = 0; set_i < QUEUE_NUM; set_i = set_i + 1) begin
                        output_TREADY_sel[set_i] = (set_i == chosen);
                    end
               end else begin
                    output_TREADY_sel = {QUEUE_NUM{1'b0}};
               end
            end
        end
    end
    
    
    
    
    
endmodule
