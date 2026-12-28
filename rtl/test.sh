srec_cat -Output oki/bos.hex -VMem 8 -Output_Block_Size 16 oki/BOS.PDX -Binary
iverilog -g2012 adpcm_tb.sv adpcm_decoder.sv adpcm_ram.sv
./a.out -fst
cd oki
for i in *.out.hex
do
    n="${i%.out.*}"
    computed=${i}.bin
    # printf "${n}\n"
    srec_cat -Output $computed -Binary ${i} -VMem -byte-swap
    expected=BOS.PDX.${i}.bin
    sox BOS.PDX.${n}.wav -t raw $expected
    printf "verifying ${n}\n"
    diff $computed $expected
done
