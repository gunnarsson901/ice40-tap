// iCE40HX8K – single LAN8720 RMII receive → UART TX to Raspberry Pi
//
// Clock domain: single 50 MHz domain from LAN8720 nINT/RETCLK pin.
//
// Data path:
//   LAN8720 RMII ---> rmii_rx ---> sync_fifo (2 KB) ---> uart_tx ---> Pi UART RX
//
// UART: 1 Mbaud 8N1 @ 50 MHz  (50 cycles/bit)
// The Pi reads raw bytes on its UART RX pin (connect to uart_tx FPGA pin).
//
// Pin mapping — see top.pcf.
`timescale 1ns/1ps

module top (
    // ----------------------------------------------------------------
    // LAN8720 RMII — inputs
    // ----------------------------------------------------------------
    input  wire       ref_clk,    // 50 MHz from LAN8720 nINT/RETCLK  (E4  / pi03_00)
    input  wire       crs_dv,     // Carrier Sense / Data Valid        (D2  / pi03_07)
    input  wire       rxd0,       // RXD  – dibit bit 0                (B2  / pi03_01)
    input  wire       rxd1,       // RX1  – dibit bit 1                (G5  / pi03_08)

    // ----------------------------------------------------------------
    // LAN8720 RMII — outputs (TX unused, driven idle)
    // ----------------------------------------------------------------
    output wire       txen,       // TX Enable                         (F5  / pi03_02)
    output wire       txd0,       // TXD – dibit bit 0                 (D1  / pi03_09)
    output wire       txd1,       // TX1 – dibit bit 1                 (B1  / pi03_03)

    // ----------------------------------------------------------------
    // LAN8720 management
    // ----------------------------------------------------------------
    output wire       mdc,        // Management clock                  (F4  / pi03_06)
    output wire       mdio_out,   // Management data (drive high=idle) (C1  / pi03_04)

    // ----------------------------------------------------------------
    // SPI slave → Raspberry Pi (reuses flash programmer SPI lines)
    // ----------------------------------------------------------------
    input  wire       spi_sck,   // R11 — Pi GPIO11 (SPI0_CLK)
    input  wire       spi_cs_n,  // R12 — Pi GPIO8  (SPI0_CE0_N)
    output wire       spi_miso   // P12 — Pi GPIO9  (SPI0_MISO)
);

    // ------------------------------------------------------------------
    // PHY reset sequencer
    // Hold phy_rst_n low for 5 000 cycles (100 µs at 50 MHz), then
    // release.  LAN8720 needs ≥100 µs reset pulse.  Auto-neg adds ~1 s
    // before link is up, handled by the PHY autonomously.
    // ------------------------------------------------------------------
    reg [12:0] rst_cnt  = 0;
    reg        phy_rst_r = 0;

    always @(posedge ref_clk) begin
        if (!phy_rst_r) begin
            if (rst_cnt == 13'd4999)
                phy_rst_r <= 1'b1;
            else
                rst_cnt <= rst_cnt + 1'b1;
        end
    end

    // phy_rst_n not exported — LAN8720 uses internal POR.
    // phy_rst_r is used as the internal reset release flag.
    wire rst_n = phy_rst_r;

    // ------------------------------------------------------------------
    // RMII RX
    // ------------------------------------------------------------------
    wire       rx_valid;
    wire [7:0] rx_data;
    wire       rx_sof;   // first byte of frame (unused here)
    wire       rx_eof;   // last byte of frame  (unused here)

    rmii_rx rx_inst (
        .clk     (ref_clk),
        .rst_n   (rst_n),
        .crs_dv  (crs_dv),
        .rxd     ({rxd1, rxd0}),
        .rx_valid(rx_valid),
        .rx_data (rx_data),
        .rx_sof  (rx_sof),
        .rx_eof  (rx_eof)
    );

    // ------------------------------------------------------------------
    // 2 KB synchronous FIFO
    // Buffers incoming bytes; SPI slave drains at Pi-controlled rate.
    // Excess bytes are silently dropped when full (wr_en gated).
    // ------------------------------------------------------------------
    wire       fifo_full;
    wire       fifo_empty;
    wire [7:0] fifo_rdata;
    wire       fifo_rd_en;

    sync_fifo #(
        .DATA_W (8),
        .DEPTH  (256),
        .ADDR_W (8)
    ) fifo_inst (
        .clk     (ref_clk),
        .rst_n   (rst_n),
        .wr_en   (rx_valid && !fifo_full),
        .wr_data (rx_data),
        .wr_full (fifo_full),
        .rd_en   (fifo_rd_en),
        .rd_data (fifo_rdata),
        .rd_empty(fifo_empty)
    );

    // ------------------------------------------------------------------
    // SPI slave — drain FIFO on demand from Pi
    // ------------------------------------------------------------------
    spi_slave spi_inst (
        .clk        (ref_clk),
        .rst_n      (rst_n),
        .fifo_data  (fifo_rdata),
        .fifo_empty (fifo_empty),
        .fifo_rd    (fifo_rd_en),
        .spi_sck    (spi_sck),
        .spi_cs_n   (spi_cs_n),
        .spi_miso   (spi_miso)
    );

    // ------------------------------------------------------------------
    // TX side — idle (no transmit in this design)
    // ------------------------------------------------------------------
    assign txen     = 1'b0;
    assign txd0     = 1'b0;
    assign txd1     = 1'b0;

    // MDIO management bus — idle state
    assign mdc      = 1'b0;
    assign mdio_out = 1'b1;   // MDIO idles high

endmodule
