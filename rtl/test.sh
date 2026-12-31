infile=evange.pdx
hex=evange.hex
srec_cat -Output oki/$hex -VMem 8 -Output_Block_Size 16 oki/$infile -Binary
iverilog -g2012 adpcm_tb.sv adpcm_decoder.sv adpcm_ram.sv
./a.out -fst
cd oki
for i in *.out.hex
do
    n="${i%.out.*}"
    computed=${i}.bin
    # printf "${n}\n"
    srec_cat -Output $computed -Binary ${i} -VMem -byte-swap
    expected=$infile.${i}.bin
    sox $infile.${n}.wav -t raw $expected
    printf "verifying ${n}\n"
    diff $computed $expected
done
