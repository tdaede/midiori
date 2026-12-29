`ifndef COMMANDS_SVH
 `define COMMANDS_SVH

// iverilog's typedef support is new and pretty broken, an enum would be nice...

 `define CMD_STOP   3'h0
 `define CMD_PLAY   3'h1
 `define CMD_STEP   3'h2
 `define CMD_VOLL   3'h3
 `define CMD_VOLR   3'h4
 `define CMD_FORM   3'h5
 `define CMD_PUSH   3'h7

`endif
