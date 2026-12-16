-------------------------------------------------------------------------------
-- seq_muldiv.vhd
--
-- Calcul sequentiel de quot = floor(a * b / d), entiers non signes, a raison
-- d'un bit par cycle : multiplication par additions/decalages (A_WIDTH
-- cycles) puis division avec restauration (A_WIDTH + B_WIDTH cycles).
--
-- Remplace les operateurs "*" et "/" combinatoires : chaque cycle ne traverse
-- plus qu'une addition ou une soustraction. La latence (moins de 100 cycles)
-- est sans effet ici, la temperature n'etant lue que tous les
-- POLL_PERIOD_CYCLES cycles.
--
-- start est pris en compte quand busy = '0' ; a, b et d sont alors memorises.
-- done dure un cycle, quot reste stable jusqu'au start suivant.
-- d = 0 n'est pas gere (quot sans signification, mais done est bien emis).
-------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity seq_muldiv is
    generic (
        A_WIDTH : positive;
        B_WIDTH : positive;
        D_WIDTH : positive
    );
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        start : in  std_logic;
        a     : in  unsigned(A_WIDTH - 1 downto 0);
        b     : in  unsigned(B_WIDTH - 1 downto 0);
        d     : in  unsigned(D_WIDTH - 1 downto 0);

        busy  : out std_logic;
        done  : out std_logic;
        quot  : out unsigned(A_WIDTH + B_WIDTH - 1 downto 0)
    );
end entity seq_muldiv;

architecture rtl of seq_muldiv is

    constant P_WIDTH : positive := A_WIDTH + B_WIDTH;

    type state_t is (ST_IDLE, ST_MUL, ST_DIV, ST_DONE);
    signal state : state_t := ST_IDLE;
    signal count : natural range 0 to P_WIDTH - 1 := 0;

    signal b_r : unsigned(B_WIDTH - 1 downto 0) := (others => '0');
    signal d_r : unsigned(D_WIDTH - 1 downto 0) := (others => '0');

    -- Multiplication : {produit partiel, bits de a restants}.
    -- Division       : {bits du dividende restants, bits du quotient}.
    signal acc : unsigned(P_WIDTH - 1 downto 0) := (others => '0');
    signal rem_r : unsigned(D_WIDTH - 1 downto 0) := (others => '0');

begin

    process (clk)
        variable sum  : unsigned(B_WIDTH downto 0);
        variable part : unsigned(D_WIDTH downto 0);
        variable diff : unsigned(D_WIDTH downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state <= ST_IDLE;
                count <= 0;
            else
                case state is

                    when ST_IDLE =>
                        if start = '1' then
                            b_r   <= b;
                            d_r   <= d;
                            acc   <= resize(a, P_WIDTH);
                            rem_r <= (others => '0');
                            count <= A_WIDTH - 1;
                            state <= ST_MUL;
                        end if;

                    when ST_MUL =>
                        sum := '0' & acc(P_WIDTH - 1 downto A_WIDTH);
                        if acc(0) = '1' then
                            sum := sum + b_r;
                        end if;
                        acc <= sum & acc(A_WIDTH - 1 downto 1);

                        if count = 0 then
                            count <= P_WIDTH - 1;
                            state <= ST_DIV;
                        else
                            count <= count - 1;
                        end if;

                    when ST_DIV =>
                        part := rem_r & acc(P_WIDTH - 1);
                        diff := part - d_r;
                        if part >= d_r then
                            rem_r <= diff(D_WIDTH - 1 downto 0);
                            acc   <= acc(P_WIDTH - 2 downto 0) & '1';
                        else
                            rem_r <= part(D_WIDTH - 1 downto 0);
                            acc   <= acc(P_WIDTH - 2 downto 0) & '0';
                        end if;

                        if count = 0 then
                            state <= ST_DONE;
                        else
                            count <= count - 1;
                        end if;

                    when ST_DONE =>
                        state <= ST_IDLE;

                end case;
            end if;
        end if;
    end process;

    busy <= '0' when state = ST_IDLE else '1';
    done <= '1' when state = ST_DONE else '0';
    quot <= acc;

end architecture rtl;
