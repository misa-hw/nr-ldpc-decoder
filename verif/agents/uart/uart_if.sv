// Register access over the serial port, as the host software does it
interface uart_if;
  logic rx = 1'b1;                         // to the chip
  logic tx;
  time  bit_time = 1000ns;                 // 1 Mbaud
  byte unsigned q[$];

  task automatic send(byte unsigned b);
    rx = 1'b0; #(bit_time);
    for (int i = 0; i < 8; i++) begin rx = b[i]; #(bit_time); end
    rx = 1'b1; #(bit_time);
  endtask

  initial forever begin
    byte unsigned b;
    @(negedge tx);
    #(bit_time * 3 / 2);
    for (int i = 0; i < 8; i++) begin b[i] = tx; #(bit_time); end
    q.push_back(b);
  end

  task automatic get(output byte unsigned b, output bit ok);
    for (int i = 0; i < 200 && q.size() == 0; i++) #(bit_time);
    ok = q.size() != 0;
    b  = ok ? q.pop_front() : 8'h00;
  endtask
endinterface
