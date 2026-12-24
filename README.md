![](docs/midiori_packing_label.svg?sanitize=true)

# midiori v3

Midiori (version 3) is the latest version of the Midiori card. For version two, please see [here](docs/v2.md).

## Features

- MIDI output compatible with CZ-8BM1, via a 3.5mm TRS MIDI Type A jack.
- PCM line level output via an AKK4432 DAC 3.5mm stereo jack.
- Analog mixer to mix X68000 system audio with a 3.5mm stereo jack.
- Two PCM modes:
  - Mercury unit V4 compatibility mode
  - Native wavetable synthesis mode
    - Note: Native mode register set subject to change.
- 8MB 10MHz system expansion RAM.
- Built in update functionality via a X68000 program.

### Currently unimplemented features

- MIDI input. The card has hardware, but the FPGA code is unfinished.
- PCM8 native driver.

## Installation

1. Remove a cover plate from a free x68000 expansion slot.
2. Slide card into expansion plate until it seats. It will take some force.
4. Attach MIDI OUT connector to MIDI in of your synthesizer, using a Type A MIDI TRS adapter if needed.
5. Attach LINE OUT connector to amplified speakers.
6. Attach X68000's LINE OUT connector to midiori's LINE IN connector.

## MIDI usage

MIDI support is driver-free. Most games will automatically detect the midiori. Some games require menu configuration or a button held during boot, consult the game manual for details.

## Mercury Unit V4 compatibility mode usage

By default, the card starts in Mercury Unit V4 Compatible mode. Software compatible with Mercury Unit will work identically. For example, to use pcm8pp:

``` batchfile
mkmu.r
pcm8pp.x -c8 -s9
```

Sample rates of 16kHz, 24kHz, and 48kHz are recommended. Other rates are currently lower quality due to use of nearest resampling.

## Native mode usage

Native mode replaces Mercury compatibility with a new mode that features:
- 8 PCM channels
  - Variable pitch (nearest resampling)
  - Volume
  - Panning
  - Looping
- Bus mastering DMA
  - The Midiori directly reads samples from system RAM. No sample upload is needed.

This can be used to implement things such as:
- MOD players
- PCM8 drivers
- Trackers / music software

## RAM expansion usage

RAM expansion is off by default, but enabled by DIP switches:

|1|2|Memory|
|-|-|-|
|Off|Off|Off|
|Off|On|2MB-10MB|
|On|Off|4MB-12MB|
|On|On|8MB-12MB|

For example, with a system with 2MB of RAM, set DIP1 to Off and DIP2 to On. The system will have 10MB of total memory.

Note that the RAM runs at the expansion card clock (10MHz). On systems such as the X68000XVI, using internal memory is preferred.

The card is designed to support overclocked systems.

## Updating

Copy UPDATER.X and the update .BIN file to the X68000, for example via a floppy.

Run:

``` batchfile
UPDATER FILE.BIN
```

Press (y) when prompted.

## Recovery

In the case of a failed update, DIP3 can be set to On and a failsafe version will be loaded. Retry the updater and switch DIP3 to Off.

## Compatibility

A list of tested games is available [here](docs/GAMES.md).

## Changelog

See [here](docs/CHANGELOG.md).

## Differences from midiori v2

- The FPGA has been expanded to a HX4K.
- MIDI Input functionality has been added.
- Bus interface has been widened to 16 bits.
- AK4432 DAC has been added.
- Mixer has been added.
- 8MB PSRAM has been added.
- Hardware to support system DMA has been added.
- Hardware to support bus mastering DMA has been added.

## Differences from midiori v1

- MIDI IN and THRU ports are not implemented.
- FIFO-Rx and FIFO-IRx are not implemented.
- FIFO-ITx start/stop/clock messages are not implemented.
- SYNC and CLICK are not implemented.
- Sequencer is not implemented.
- GPIO is not implemented.
- Address is locked to 0xeafa00.
- IRQ is locked to slot+2.
- Baud rate is locked to 31250 bps, 8n1.
- 32-byte, null terminated version string, readable by writing
  the index (0-31) to 0xF4 and reading the current byte from 0xF5.
- 68k bus is implemented natively and timings are generally faster.
