library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.pBus_savestates.all;

entity gbse_ff72_timing_tb is
    generic (
        deferred_pop : boolean := true
    );
end entity;

architecture sim of gbse_ff72_timing_tb is
    signal clk              : std_logic := '0';
    signal ce               : std_logic := '0';
    signal clkdiv           : unsigned(1 downto 0) := (others => '0');
    signal reset_n          : std_logic := '0';
    signal mreq_n           : std_logic;
    signal rd_n             : std_logic;
    signal wr_n             : std_logic;
    signal addr             : std_logic_vector(15 downto 0);
    signal cpu_di           : std_logic_vector(7 downto 0);
    signal cpu_do           : std_logic_vector(7 downto 0);
    signal old_rd_n         : std_logic := '1';
    signal read_pending     : std_logic := '0';
    signal bridge_ready     : std_logic;
    signal bridge_index     : integer range 0 to 3 := 0;
    signal bridge_data      : std_logic_vector(7 downto 0);
    signal observed         : std_logic_vector(31 downto 0) := (others => '0');
    signal observed_mask    : std_logic_vector(3 downto 0) := (others => '0');

    function program_byte(a : unsigned(15 downto 0))
        return std_logic_vector is
    begin
        case to_integer(a) is
            -- Four copies of: LD A,($FF72); LD ($C000+n),A
            when 16#0000# => return x"FA";
            when 16#0001# => return x"72";
            when 16#0002# => return x"FF";
            when 16#0003# => return x"EA";
            when 16#0004# => return x"00";
            when 16#0005# => return x"C0";
            when 16#0006# => return x"FA";
            when 16#0007# => return x"72";
            when 16#0008# => return x"FF";
            when 16#0009# => return x"EA";
            when 16#000A# => return x"01";
            when 16#000B# => return x"C0";
            when 16#000C# => return x"FA";
            when 16#000D# => return x"72";
            when 16#000E# => return x"FF";
            when 16#000F# => return x"EA";
            when 16#0010# => return x"02";
            when 16#0011# => return x"C0";
            when 16#0012# => return x"FA";
            when 16#0013# => return x"72";
            when 16#0014# => return x"FF";
            when 16#0015# => return x"EA";
            when 16#0016# => return x"03";
            when 16#0017# => return x"C0";
            when 16#0018# => return x"76"; -- HALT
            when others   => return x"00";
        end case;
    end function;
begin
    clk <= not clk after 5 ns;

    -- Match speedcontrol's normal-mode cadence: CE rises on a falling clock
    -- edge and remains high across exactly one rising edge out of every four.
    clock_enable : process(clk)
    begin
        if falling_edge(clk) then
            ce <= '0';
            if clkdiv = "00" then
                ce <= '1';
            end if;
            clkdiv <= clkdiv + 1;
        end if;
    end process;

    bridge_data <= x"00" when bridge_index = 0 else
                   x"01" when bridge_index = 1 else
                   x"FE" when bridge_index = 2 else
                   x"FF";

    cpu_di <= bridge_data when addr = x"FF72" else
              program_byte(unsigned(addr));

    bridge_ready <=
        (ce and read_pending and rd_n) when deferred_pop else
        (ce and old_rd_n and not rd_n) when addr = x"FF72" else '0';

    cpu : entity work.GBse
        port map (
            RESET_n           => reset_n,
            CLK_n             => clk,
            CLKEN             => ce,
            WAIT_n            => '1',
            INT_n             => '1',
            NMI_n             => '1',
            BUSRQ_n           => '1',
            M1_n              => open,
            MREQ_n            => mreq_n,
            IORQ_n            => open,
            RD_n              => rd_n,
            WR_n              => wr_n,
            RFSH_n            => open,
            HALT_n            => open,
            BUSAK_n           => open,
            STOP              => open,
            WRITE_CYCLE       => open,
            TSTATE1           => open,
            TSTATE2           => open,
            TSTATE3           => open,
            TSTATE4           => open,
            TSTATEo           => open,
            A                 => addr,
            DI                => cpu_di,
            DO                => cpu_do,
            isGBC             => '1',
            SaveStateBus_Din  => (others => '0'),
            SaveStateBus_Adr  => (others => '0'),
            SaveStateBus_wren => '0',
            SaveStateBus_rst  => '0',
            SaveStateBus_Dout => open
        );

    handshake : process(clk)
    begin
        if rising_edge(clk) then
            if reset_n = '0' then
                old_rd_n <= '1';
                read_pending <= '0';
                bridge_index <= 0;
            else
                if ce = '1' then
                    old_rd_n <= rd_n;

                    if addr = x"FF72" and old_rd_n = '1' and rd_n = '0' then
                        read_pending <= '1';
                    elsif read_pending = '1' and rd_n = '1' then
                        read_pending <= '0';
                    end if;
                end if;

                if bridge_ready = '1' and bridge_index < 3 then
                    bridge_index <= bridge_index + 1;
                end if;
            end if;
        end if;
    end process;

    capture_writes : process(clk)
        variable slot : integer;
    begin
        if falling_edge(clk) then
            if mreq_n = '0' and wr_n = '0' and
               unsigned(addr) >= to_unsigned(16#C000#, 16) and
               unsigned(addr) <= to_unsigned(16#C003#, 16) then
                slot := to_integer(unsigned(addr(1 downto 0)));
                observed(slot * 8 + 7 downto slot * 8) <= cpu_do;
                observed_mask(slot) <= '1';
            end if;
        end if;
    end process;

    stimulus : process
    begin
        wait for 60 ns;
        wait until falling_edge(clk);
        reset_n <= '1';

        for i in 0 to 2400 loop
            wait until rising_edge(clk);
            exit when observed_mask = "1111";
        end loop;
        wait until falling_edge(clk);

        assert observed_mask = "1111"
            report "CPU did not complete four FF72 reads" severity failure;
        if deferred_pop then
            assert observed = x"FFFE0100"
                report "deferred pop did not preserve all four bytes" severity failure;
        else
            assert observed = x"FFFFFE01"
                report "early pop did not reproduce byte shift" severity failure;
        end if;

        report "PASS: GBse FF72 read/pop timing" severity note;
        std.env.finish;
    end process;
end architecture;
