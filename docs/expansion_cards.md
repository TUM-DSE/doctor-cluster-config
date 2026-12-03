# Expansion cards and slots

Note also the auto-generated [PCI slots](./expansion_cards_autogen.md) enumeration, [GPU list](./gpu.md), [Intel FPGA setup](./intel-fpgas.md), and [Adric switch](./adric.md) (which the NIC/FPGA ports below connect to).

Parameters to consider for matching cards to slots:

    - long or short: size of slot
    - height: how many pci slots does the card take up? Is it a fat FPGA?
    - internal/external: does the slot need to be accessible from the outside (to plug cables in)

## List of cards

Intel FPGAs (Arria/Stratix/Agilex) — toolchain and usage notes: [intel-fpgas.md](./intel-fpgas.md).

- 1x Intel Arria 10 GX FPGA Development Kit (high profile, dual slot)
    - office 01.07.60
- 1x Intel Stratix 10 GX FPGA Development Kit H-Tile (high profile, dual slot)
    - office 01.07.60
- 1x Intel Agilex 7 FPGA I-Series Development Kit 2x R-Tile and 1x F-Tile (high profile, dual slot)
    - hardware room (inside a workstation)
- 1x (Intel) Napatech F2070X Infrastructure Processing Unit (IPU) (high profile, dual slot)
    - TBD
- 3x AMD/Xilinx Alveo U50 FPGA (low profile, single slot)
    - sakura
        - MAC1: 00:0A:35:06:AE:13
    - hinoki
        - MAC: 
    - office 01.07.060 (workstation; moved from momiji 2026-11)
        - MAC: 00:0A:35:0E:70:60 
- 4x AMD/Xilinx Alveo U280 FPGA (high profile, dual slot)
    - momiji
        - MAC1: 00:0A:35:0C:EF:30 (momiji-adric10)
        - MAC2: 00:0A:35:0C:EF:31
    - office 01.07.060 (workstation; moved from clara 2026-12, off the adric switch)
        - MAC1: 00:0A:35:0E:24:F2 (was clara-adric11)
        - MAC2: 00:0A:35:0E:24:F3
    - rose
        - MAC1: 00:0A:35:0E:24:E6 (clara-adric9)
        - MAC2: 00:0A:35:0E:24:E7
    - amy
        - MAC1: 00:0A:35:0E:24:D6 (clara-adric12)
        - MAC2: 00:0A:35:0E:24:D7
- 3x AMD/Xilinx Alveo SN1022 100GbE SmartNIC
    - office 01.07.060
    - firmware bundle_id 1.1.1.1021
- 2x AMD/Xilinx Alveo V80 FPGA (high profile, dual slot)
    - rose
        - MAC1: 00:0A:35:26:07:40
        - MAC2: 00:0A:35:26:07:41
        - MAC3: 00:0A:35:26:07:42
        - MAC4: 00:0A:35:26:07:43 (rose-clara)
    - amy (Serial XFL1A3A2MN3U, AMC 2.4.0; moved from clara 2026-10, BDF reassigned on amy; P1 cabled direct to jamie ConnectX-7 P2 (60:5e:65:c6:79:ed), no switch)
        - MAC1: 00:0A:35:26:32:E0
        - MAC2: 00:0A:35:26:32:E1
        - MAC3: 00:0A:35:26:32:E2
        - MAC4: 00:0A:35:26:32:E3
- 10x Intel E810-C 100GbE NIC (high and low profile, dual and single port, single slot)
    - graham: dual port. (graham-adric1,graham-vislor)
        - MAC1: b4:96:91:a4:1c:f0
        - MAC2: b4:96:91:a4:1c:f1
    - jackson: dual port. (jackson-christina,jackson-christina)
        - MAC1: b4:96:91:a4:1b:88
        - MAC2: b4:96:91:a4:1b:89
    - christina: dual port. (christina-jackson,christina-jackson)
        - MAC1:
        - MAC2:
    - wilfred: single port. (wilfred-amy)
        - MAC: b4:96:91:b3:8b:04
    - river: single port. ()
        - MAC: b4:96:91:b3:8b:3c
    - amy: single port. (amy-adric7)
        - MAC: b4:96:91:b3:8a:90
    - clara: single port. (amy-adric8)
        - MAC: b4:96:91:f2:63:00  
    - rose: single port. (amy-adric16)
        - MAC: b4:96:91:aa:95:68
    - vislor: single port (vislor-graham)
        - MAC: 30:3e:a7:05:d0:98 
    - martha: single port (martha-jackson)
        - MAC:
- 7x Broadcom BCM57416 10G NIC (RJ-45)
    - graham: dual port. RJ-45 (graham-graham,graham-graham)
    - ryan: dual port. RJ-45 (ryan-ryan,none)
- 3x BCM57412 10G NIC (SFP+)
    - clara (internet/uplink, clara-adric34)
    - rose (internet/uplink, none)
    - amy (internet/uplink, amy-adric33)
- 5x Intel X550 10G NIC (RJ-45)
    - adelaide (wilfred-adelaide, wilfred-adelaide)
    - christina (river-chistina, river-christina)
    - jackson 
    - river (christina-river, christina-river)
    - wilfred (adelaide-wilfred, adelaide-wilfred)
- 2x Mellanox ConnectX-4 10G NIC (SFI/SFP+?) - in former bill/nardole servers
- 1x Intel X710 10G NIC (SFI/SFP+?)
    - jack
- 4x PCI Samsung PM173X NVMe drive (high profile, low profile mod, x4?)
    - 2x graham: (boot, experiments)
    - 1x ryan: (boot)
    - 1x adelaide: (experiments)
- 2x Mellanox ConnectX-7 200G NIC:
    - jamie: dual port. (none, jamie-amy)
        - MAC1: 60:5e:65:c6:79:ec
        - MAC2: 60:5e:65:c6:79:ed (ens3f1np1, PCI 0000:64:00.1) — direct cable to amy V80 P1, no switch
    - ian: dual port (ian-river)
        - MAC1: 60:5e:65:c6:3c:7c
        - MAC2: 60:5e:65:c6:3c:7d
    - polly (,)
    - steve: dual port. (steve-steve [200G loopback], steve-steve [200G loopback])

Onboard (not listed by [List of slots](#List of slots)):

- Intel X720
    - jack: 2 ports RJ-45 (jack-jack,jack-jack), 2 port SFP+ (internet,none)
- Intel 82599ES: 2 port RJ-45
    - christina: (uplink, ) 
    - adelaide: (uplink, ) 
    - wilfred: (uplink, ) 
    - river: (uplink, ) 
    - probably jackson: (none-none)
- Mellanox ConnectX-6
    - vislor: 2 ports RJ-45 (,)
    - martha: 2 ports SFP (uplink, none)

(^ list last updated 29.06.2026)

