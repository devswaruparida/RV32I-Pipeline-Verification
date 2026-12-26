`timescale 1ns/1ps

interface dut_if(input logic clk); // interface
    bit reset = 1; // start with the CPU held in reset
    bit preload; // put 10 in memory before the load test
    int test_id;
    logic [31:0] code [0:5];
    wire [31:0] pc_f, pc_d, pc_e, pc_w, result; // instruction addresses at fetch, decode, execute and writeback, plus the answer
    wire [31:0] instr_d, instr_e;
    wire [4:0] rd; // register getting the answer
    wire [1:0] fwd_a, fwd_b; // where the two inputs come from
    wire stall_f, stall_d, flush_d, flush_e, taken; // stall means wait, flush means discard
    wire write_en, mem_write;
endinterface

class transaction;
    int id; // which program is running
    bit [31:0] code [0:5]; // driver uses these six instruction slots

    logic [31:0] pc_f, pc_d, pc_e, pc_w, result, instr_d, instr_e;
    logic [4:0] rd;
    logic [1:0] a, b;
    logic stall_f, stall_d, flush_d, flush_e, taken, write_en, mem_write;

    function void display();
        $display("Program %0d prepared", id);
    endfunction
endclass

class generator;
    mailbox #(transaction) gen2drv; // send programs to the driver

    function new(mailbox #(transaction) gen2drv);
        this.gen2drv = gen2drv;
    endfunction

    task main();
        transaction tr;
        for (int i = 1; i <= 5; i++) begin
            tr = new(); // start a fresh program
            tr.id = i;
            for (int j = 0; j < 6; j++)
                tr.code[j] = 32'h00000013; // unused slots do nothing

            case (i)
                1: begin // forwarding
                    tr.code[0] = 32'h00a00093; // x1 = 10
                    tr.code[1] = 32'h01400113; // x2 = 20
                    tr.code[2] = 32'h002081b3; // x3 = x1 + x2
                    tr.code[3] = 32'h40118233; // x4 = x3 - x1
                end
                2: begin // load followed by an add
                    tr.code[0] = 32'h00002083; // load 10 from address 0
                    tr.code[1] = 32'h00108133; // x2 = x1 + x1
                    tr.code[2] = 32'h401101b3; // x3 = x2 - x1
                end
                3: begin // taken branch
                    tr.code[0] = 32'h00500093; // x1 = 5
                    tr.code[1] = 32'h00500113; // x2 = 5
                    tr.code[2] = 32'h00208663; // jump to slot 5 if equal
                    tr.code[3] = 32'h06300193; // skip x3 = 99
                    tr.code[4] = 32'h05800213; // skip x4 = 88
                    tr.code[5] = 32'h02a00293; // x5 = 42
                end
                4: begin // newest value wins
                    tr.code[0] = 32'h00a00093; // x1 = 10
                    tr.code[1] = 32'h00508093; // x1 += 5
                    tr.code[2] = 32'h00308093; // x1 += 3
                    tr.code[3] = 32'h00108133; // x2 = x1 + x1
                end
                5: begin // x0 stays zero
                    tr.code[0] = 32'h06300013; // try writing 99 to x0
                    tr.code[1] = 32'h00700093; // x1 = x0 + 7
                    tr.code[2] = 32'h00100133; // x2 = x0 + x1
                    tr.code[3] = 32'h000101b3; // x3 = x2 + x0
                    tr.code[4] = 32'h00000233; // x4 = x0 + x0
                end
            endcase
            tr.display();
            gen2drv.put(tr); // pass the program to the driver
        end
    endtask
endclass

class driver; // load each program
    virtual dut_if vif;
    mailbox #(transaction) gen2drv;

    function new(mailbox #(transaction) gen2drv, virtual dut_if vif);
        this.gen2drv = gen2drv;
        this.vif = vif;
    endfunction

    task main();
        transaction tr;
        repeat (5) begin
            gen2drv.get(tr); // wait for the next program
            vif.test_id = tr.id;
            $display("START test %0d", tr.id); // tell Python which test is running
            vif.reset = 1;
            vif.preload = (tr.id == 2);
            for (int i=0; i<6; i++)
                vif.code[i] = tr.code[i];

            repeat (5) @(negedge vif.clk); // hold reset for five clocks
            vif.preload = 0;
            vif.reset = 0; // the top loads the instructions here
            repeat (14) @(negedge vif.clk); // allow time for the last answer to arrive
            #1; // let the monitor finish sampling
        end
    endtask
endclass

class monitor; // watch the processor
    virtual dut_if vif;
    mailbox #(transaction) mon2scb;

    function new(virtual dut_if vif, mailbox #(transaction) mon2scb);
        this.vif = vif;
        this.mon2scb = mon2scb;
    endfunction

    task main();
        transaction tr;
        repeat (5) begin
            @(negedge vif.reset); // start watching when reset goes low
            repeat (14) begin
                @(posedge vif.clk);
                #1; // let the CPU outputs settle
                tr = new(); // take a fresh snapshot each cycle
                tr.id = vif.test_id;
                tr.pc_f = vif.pc_f;
                tr.pc_d = vif.pc_d;
                tr.pc_e = vif.pc_e;
                tr.pc_w = vif.pc_w;
                tr.instr_d = vif.instr_d;
                tr.instr_e = vif.instr_e;
                tr.rd = vif.rd;
                tr.result = vif.result;
                tr.write_en = vif.write_en;
                tr.mem_write = vif.mem_write;
                tr.a = vif.fwd_a;
                tr.b = vif.fwd_b;
                tr.stall_f = vif.stall_f;
                tr.stall_d = vif.stall_d;
                tr.flush_d = vif.flush_d;
                tr.flush_e = vif.flush_e;
                tr.taken = vif.taken;
                mon2scb.put(tr); // send this snapshot to the checker
            end
        end
    endtask
endclass

class scoreboard;
    mailbox #(transaction) mon2scb; // receives one snapshot per clock
    transaction tr;
    bit [4:0] dest [0:5]; // zero means no register change to check
    int expected [0:5];
    int slot, writes, stalls, branches, checks;
    bit check_hold, check_target;

    function new(mailbox #(transaction) mon2scb);
        this.mon2scb = mon2scb;
    endfunction

    function void set_answers(int number);
        for (int i = 0; i < 6; i++) begin
            dest[i] = 0;
            expected[i] = 0;
        end
        case (number)
            1: begin // forwarding
                dest[0] = 1; expected[0] = 10; // x1 should hold 10
                dest[1] = 2; expected[1] = 20; // x2 should hold 20
                dest[2] = 3; expected[2] = 30; // x3 should hold 30
                dest[3] = 4; expected[3] = 20; // x4 should hold 20
            end
            2: begin // load followed by an add
                dest[0] = 1; expected[0] = 10; // x1 should hold 10
                dest[1] = 2; expected[1] = 20; // x2 should hold 20
                dest[2] = 3; expected[2] = 10; // x3 should hold 10
            end
            3: begin // taken branch
                dest[0] = 1; expected[0] = 5; // x1 should hold 5
                dest[1] = 2; expected[1] = 5; // x2 should hold 5
                dest[5] = 5; expected[5] = 42; // x5 should hold 42
            end
            4: begin // newest value wins
                dest[0] = 1; expected[0] = 10; // x1 should hold 10
                dest[1] = 1; expected[1] = 15; // x1 should hold 15
                dest[2] = 1; expected[2] = 18; // x1 should hold 18
                dest[3] = 2; expected[3] = 40; // deliberate mistake, 18 + 18 is 36
            end
            5: begin // x0 stays zero
                dest[1] = 1; expected[1] = 7; // x1 should hold 7
                dest[2] = 2; expected[2] = 7; // x2 should hold 7
                dest[3] = 3; expected[3] = 7; // x3 should hold 7
                dest[4] = 4; expected[4] = 0; // x4 should hold 0
            end
        endcase
    endfunction

    function void skip_empty(); // skip instructions without a register result
        while (slot < 6 && dest[slot] == 0)
            slot++;
    endfunction

    task check_write();
        if (tr.mem_write !== 0 || $isunknown(tr.write_en))
            $fatal(1,"unexpected store or unknown write enable");
        if (tr.write_en && $isunknown(tr.rd))
            $fatal(1,"unknown destination");
        if (tr.write_en && tr.rd != 0) begin // ignore writes to x0
            if (slot >= 6)
                $fatal(1,"extra write to x%0d",tr.rd);
            if (tr.pc_w !== slot*4 || tr.rd !== dest[slot] || // each instruction takes four bytes
                tr.result !== expected[slot])
                $fatal(1,"test %0d expected pc=%0d x%0d=%0d, got pc=%0d x%0d=%0d",
                       tr.id,slot*4,dest[slot],expected[slot],tr.pc_w,tr.rd,tr.result);
            $display("  x%0d = %0d",tr.rd,tr.result);
            writes++;
            slot++;
            skip_empty();
        end
    endtask

    task forward(input logic [1:0] a, input logic [1:0] b);
        if (tr.a !== a || tr.b !== b) // 0 = register file, 1 = writeback, 2 = memory stage
            $fatal(1,"wrong forwarding in test %0d at pc %0d",tr.id,tr.pc_e);
        checks++;
    endtask

    task check_pipeline();
        if ($isunknown({tr.stall_f,tr.stall_d,tr.flush_e,tr.flush_d,tr.taken}))
            $fatal(1,"unknown pipeline control");
        if (check_hold) begin // one cycle later, check that the dependent instruction waited
            if (tr.pc_f !== 8 || tr.pc_d !== 4 || tr.instr_d !== 32'h00108133 || tr.instr_e !== 0)
                $fatal(1,"load-use bubble missing");
            check_hold = 0;
        end
        if (check_target) begin // the next fetch should be at address 20
            if (tr.pc_f !== 20 || tr.instr_d !== 0 || tr.instr_e !== 0)
                $fatal(1,"branch redirect failed");
            check_target = 0;
        end

        if (tr.id == 2 && tr.instr_e === 32'h00002083 && tr.instr_d === 32'h00108133) begin
            if (!tr.stall_f || !tr.stall_d || !tr.flush_e || tr.flush_d || tr.taken)
                $fatal(1,"missing load-use stall");
            stalls++;
            check_hold = 1; // check the bubble on the next clock
        end else if (tr.id == 3 && tr.pc_e == 8) begin
            if (tr.stall_f || tr.stall_d || !tr.flush_e || !tr.flush_d || !tr.taken)
                $fatal(1,"missing branch flush");
            branches++;
            check_target = 1; // check the branch destination next cycle
        end else if (tr.stall_f || tr.stall_d || tr.flush_e || tr.flush_d || tr.taken)
            $fatal(1,"unexpected pipeline control in test %0d",tr.id);

        case (tr.id)
            1: begin
                if (tr.pc_e == 8)  forward(1,2); // x1 from writeback, x2 from memory stage
                if (tr.pc_e == 12) forward(2,0);
            end
            2: begin
                if (tr.pc_e == 4) forward(1,1);
                if (tr.pc_e == 8) forward(2,0);
            end
            3: if (tr.pc_e == 12 || tr.pc_e == 16)
                   $fatal(1,"skipped instruction reached execute");
            4: begin
                if (tr.pc_e == 8)  forward(2,0);
                if (tr.pc_e == 12) forward(2,2); // both inputs must use the newest x1
            end
            5: begin
                if (tr.pc_e == 4)  forward(0,0);
                if (tr.pc_e == 8)  forward(0,2);
                if (tr.pc_e == 12) forward(2,0);
                if (tr.pc_e == 16) forward(0,0);
            end
        endcase
    endtask

    task main();
        for (int number = 1; number <= 5; number++) begin
            set_answers(number); // prepare the correct answers
            slot = 0;
            writes = 0;
            checks = 0;
            stalls = 0;
            branches = 0;
            skip_empty();
            repeat (14) begin
                mon2scb.get(tr); // get the actual CPU signals
                if (tr.id != number) $fatal(1,"wrong test number");
                check_pipeline();
                check_write();
            end
            if (slot != 6 || check_hold || check_target) $fatal(1,"unfinished test");
            if (tr.id == 2 && stalls != 1) $fatal(1,"expected one stall");
            if (tr.id == 3 && branches != 1) $fatal(1,"expected one branch");
            if (tr.id == 5 && checks != 4) $fatal(1,"missing x0 checks");
            if (tr.id != 3 && tr.id != 5 && checks != 2) $fatal(1,"missing forwarding checks");
            $display("PASS test %0d: %0d writes, %0d stalls, %0d branches",tr.id,writes,stalls,branches);
        end
    endtask
endclass

class agent;
    generator gen;
    driver drv;
    monitor mon;

    function new(mailbox #(transaction) gen2drv,
                 mailbox #(transaction) mon2scb,
                 virtual dut_if vif);
        gen = new(gen2drv); // make the programs
        drv = new(gen2drv, vif); // apply them to the CPU
        mon = new(vif, mon2scb); // watch the CPU
    endfunction
endclass

class environment; // connect and run
    mailbox #(transaction) gen2drv;
    mailbox #(transaction) mon2scb;
    agent agt;
    scoreboard scb;

    function new(virtual dut_if vif);
        gen2drv = new();
        mon2scb = new();
        agt = new(gen2drv, mon2scb, vif);
        scb = new(mon2scb);
    endfunction

    task main();
        fork // run these four tasks together
            agt.gen.main();
            agt.drv.main();
            agt.mon.main();
            scb.main();
        join
    endtask
endclass

class test; // start the environment
    environment env;
    function new(virtual dut_if vif);
        env = new(vif);
    endfunction
    task main();
        env.main();
    endtask
endclass

module tb_top; // connect the hardware
    bit clk = 0;
    always #5 clk = ~clk; // one full clock takes 10 ns
    dut_if intf(clk);
    test t;

    pl_riscv_cpu dut ( // processor RTL by Sreeram-Ramesh on GitHub
        .clk(clk), .reset(intf.reset), .Ext_MemWrite(intf.preload),
        .WriteData(), .DataAdr(), .ReadData(), .ALUResultW(), .WriteDataW(),
        .Ext_DataAdr(32'd0), .Ext_WriteData(32'd10),
        .PCW(intf.pc_w), .Result(intf.result), .MemWrite(intf.mem_write)
    );

    assign intf.pc_f = dut.rvcpu.dp.PCF;
    assign intf.pc_d = dut.rvcpu.dp.PCD;
    assign intf.pc_e = dut.rvcpu.dp.PCE;
    assign intf.instr_d = dut.rvcpu.dp.InstrD;
    assign intf.instr_e = dut.rvcpu.dp.InstrE;
    assign intf.rd = dut.rvcpu.dp.RdW;
    assign intf.write_en = dut.rvcpu.dp.RegWriteW;
    assign intf.fwd_a = dut.rvcpu.dp.ForwardAE;
    assign intf.fwd_b = dut.rvcpu.dp.ForwardBE;
    assign intf.stall_f = dut.rvcpu.dp.StallF;
    assign intf.stall_d = dut.rvcpu.dp.StallD;
    assign intf.flush_d = dut.rvcpu.dp.FlushD;
    assign intf.flush_e = dut.rvcpu.dp.FlushE;
    assign intf.taken = dut.rvcpu.dp.PCSrcE;

    always @(posedge intf.reset or negedge intf.reset) begin // clear on reset, then load the program
        for (int i=0; i<6; i++) begin
            if (intf.reset) dut.instrmem.instr_ram[i] = 32'h00000013;
            else dut.instrmem.instr_ram[i] = intf.code[i];
        end
    end

    initial begin
        $dumpfile("layered.vcd");
        $dumpvars(0, tb_top);
        #1; // wait for the hex loader
        for (int i=0; i<512; i++)
            dut.instrmem.instr_ram[i] = 32'h00000013;
        t = new(intf);
        t.main();
        $display("ALL 5 TESTS PASSED");
        $finish;
    end

    initial #1200 $fatal(1,"timeout"); // stop if the test gets stuck
endmodule
