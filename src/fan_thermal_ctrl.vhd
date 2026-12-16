-------------------------------------------------------------------------------
-- fan_thermal_ctrl.vhd
--
-- Loi de commande temperature -> duty cycle (asservissement statique,
-- interpolation lineaire par morceaux) :
--
--   temp <= t_min           => duty = duty_min
--   temp >= t_max           => duty = duty_max
--   t_min < temp < t_max    => interpolation lineaire entre duty_min et
--                              duty_max
--
-- duty_min/duty_max sont exprimes dans la meme unite que period_reg du
-- module PWM (nombre de coups d'horloge), pas en pourcentage.
--
-- NOTE SYNTHESE : l'interpolation (une multiplication 16x32 et une division)
-- est calculee en sequentiel par seq_muldiv.vhd, un bit par cycle, et non plus
-- en un seul cycle. duty_valid suit donc temp_valid de quelques cycles (bornes
-- atteintes) a 70 cycles environ (interpolation). Les entrees sont memorisees
-- au debut du calcul : une ecriture AXI en cours de calcul ne s'applique qu'a
-- la mesure suivante. Si temp_valid arrive pendant un calcul, la demande est
-- retenue et servie avec la temperature presente a la fin de celui-ci.
-------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity fan_thermal_ctrl is
    port (
        clk           : in  std_logic;
        rst           : in  std_logic;

        -- Entree temperature (centidegres C, signe)
        temp_centideg : in  signed(15 downto 0);
        temp_valid    : in  std_logic;

        -- Seuils et bornes de duty (configurables via AXI depuis le top)
        t_min         : in  signed(15 downto 0);
        t_max         : in  signed(15 downto 0);
        duty_min      : in  unsigned(31 downto 0);
        duty_max      : in  unsigned(31 downto 0);

        -- Sortie
        duty_auto     : out unsigned(31 downto 0);
        duty_valid    : out std_logic
    );
end entity fan_thermal_ctrl;

architecture rtl of fan_thermal_ctrl is

    type state_t is (ST_IDLE, ST_COMPARE, ST_START, ST_WAIT);
    signal state   : state_t := ST_IDLE;
    signal pending : std_logic := '0';

    -- Entrees memorisees pour la duree du calcul
    signal temp_r     : signed(15 downto 0) := (others => '0');
    signal t_min_r    : signed(15 downto 0) := (others => '0');
    signal t_max_r    : signed(15 downto 0) := (others => '0');
    signal duty_min_r : unsigned(31 downto 0) := (others => '0');
    signal duty_max_r : unsigned(31 downto 0) := (others => '0');

    -- Operandes de l'interpolation. Quand elle est lancee,
    -- t_min < temp < t_max : les deux ecarts sont strictement positifs et
    -- tiennent sur 16 bits non signes, et le diviseur ne peut pas etre nul.
    signal temp_offset : unsigned(15 downto 0) := (others => '0');
    signal temp_span   : unsigned(15 downto 0) := (others => '0');
    signal duty_span   : unsigned(31 downto 0) := (others => '0');

    signal muldiv_start : std_logic;
    signal muldiv_done  : std_logic;
    signal interp       : unsigned(47 downto 0);

    signal duty_auto_i  : unsigned(31 downto 0) := (others => '0');
    signal duty_valid_i : std_logic := '0';

begin

    muldiv_start <= '1' when state = ST_START else '0';

    -- interp = temp_offset * duty_span / temp_span
    u_interp : entity work.seq_muldiv
        generic map (
            A_WIDTH => 16,
            B_WIDTH => 32,
            D_WIDTH => 16
        )
        port map (
            clk   => clk,
            rst   => rst,
            start => muldiv_start,
            a     => temp_offset,
            b     => duty_span,
            d     => temp_span,
            busy  => open,
            done  => muldiv_done,
            quot  => interp
        );

    process (clk)
    begin
        if rising_edge(clk) then
            duty_valid_i <= '0';

            if rst = '1' then
                state       <= ST_IDLE;
                pending     <= '0';
                duty_auto_i <= (others => '0');
            else
                if temp_valid = '1' then
                    pending <= '1';
                end if;

                case state is

                    when ST_IDLE =>
                        if temp_valid = '1' or pending = '1' then
                            pending    <= '0';
                            temp_r     <= temp_centideg;
                            t_min_r    <= t_min;
                            t_max_r    <= t_max;
                            duty_min_r <= duty_min;
                            duty_max_r <= duty_max;
                            state      <= ST_COMPARE;
                        end if;

                    when ST_COMPARE =>
                        temp_offset <= unsigned(temp_r - t_min_r);
                        temp_span   <= unsigned(t_max_r - t_min_r);
                        duty_span   <= duty_max_r - duty_min_r;

                        if temp_r <= t_min_r then
                            duty_auto_i  <= duty_min_r;
                            duty_valid_i <= '1';
                            state        <= ST_IDLE;
                        elsif temp_r >= t_max_r then
                            duty_auto_i  <= duty_max_r;
                            duty_valid_i <= '1';
                            state        <= ST_IDLE;
                        else
                            state <= ST_START;
                        end if;

                    when ST_START =>
                        state <= ST_WAIT;

                    when ST_WAIT =>
                        if muldiv_done = '1' then
                            -- temp_offset < temp_span : le quotient est
                            -- inferieur a duty_span, donc tient sur 32 bits.
                            duty_auto_i  <= duty_min_r + interp(31 downto 0);
                            duty_valid_i <= '1';
                            state        <= ST_IDLE;
                        end if;

                end case;
            end if;
        end if;
    end process;

    duty_auto  <= duty_auto_i;
    duty_valid <= duty_valid_i;

end architecture rtl;
