with Ada.Text_IO;
with GENI_UART;
with Interfaces; use Interfaces;
with Native_Memory;
procedure Native_Driver_Tests is
   Registers                 : array (0 .. 16#900# / 4) of Unsigned_32 := (others => 0);
   Reads, Writes, FIFO_Reads : Natural                                 := 0;
   Completion                : Unsigned_32                             := 0;
   function Read (Offset : Unsigned_32) return Unsigned_32 is
   begin
      if Offset = 16#610# then
         Reads := Reads + 1;
      elsif Offset = 16#780# then
         FIFO_Reads := FIFO_Reads + 1;
      end if;
      return Registers (Natural (Offset) / 4);
   end Read;
   procedure Write (Offset, Value : Unsigned_32) is
   begin
      Writes                           := Writes + 1;
      Registers (Natural (Offset) / 4) := Value;
      if Offset = 16#618# then
         Registers (16#610# / 4) := Registers (16#610# / 4) and not Value;
      elsif Offset = 16#700# then
         Registers (16#610# / 4) := Completion;
      end if;
   end Write;
   package Port is new GENI_UART (Read, Write, 3);
   use type Port.Read_Result;
   use type Native_Memory.Table;
   procedure Reset is
   begin
      Registers              := (others => 0);
      Registers (16#68# / 4) := 16#201#;
      Registers (16#48# / 4) := 17;
      Registers (16#4C# / 4) := 17;
      Reads                  := 0;
      Writes                 := 0;
      FIFO_Reads             := 0;
   end Reset;
   type Offsets is array (Positive range <>) of Natural;
   T        : aliased Native_Memory.Tables;
   RAM      : constant Unsigned_64 := 16#1_8000_0000#;
   At_Table : constant Unsigned_64 := RAM + 16#210000#;
   Alias    : Unsigned_64;
   Result   : Port.Read_Result;
   C        : Character;
begin
   for Offset of Offsets'(16#68#, 16#48#, 16#4C#, 16#64#, 16#258#, 16#40#, 16#800#) loop
      Reset;
      Registers (Offset / 4) := (if Offset in 16#68# | 16#48# | 16#4C# then 0 else 1);
      pragma Assert (not Port.Open and then Writes = 0);
   end loop;
   Reset;
   pragma Assert (Port.Open);
   Registers (16#610# / 4) := 1; -- A previous transaction completed.
   pragma Assert (not Port.Put ('A') and then Reads = 3);
   Completion := 9; -- A simultaneous error takes precedence over completion.
   pragma Assert (not Port.Put ('A') and then Reads = 4);
   Completion := 1;
   pragma Assert (Port.Put ('A') and then Reads = 5);
   for N in 0 .. 7 loop
      declare
         State : Port.Receive_State;
         Count : constant Natural := (if N = 0 then 4 else N);
      begin
         Reset;
         Port.Poll (State, Result, C);
         pragma Assert (Result = Port.Empty and then FIFO_Reads = 0);
         Registers (16#804# / 4) := 16#8000_0001# or Shift_Left (Unsigned_32 (N), 28);
         Registers (16#780# / 4) := 16#44434241#;
         if N > 4 then
            Port.Poll (State, Result, C);
            pragma Assert (Result = Port.Failed and then FIFO_Reads = 0);
         else
            for I in 1 .. Count loop
               Port.Poll (State, Result, C);
               pragma Assert (Result = Port.Received and then C = Character'Val (64 + I));
            end loop;
            pragma Assert (FIFO_Reads = 1);
         end if;
         Registers (16#640# / 4) := 4;
         Port.Poll (State, Result, C);
         pragma Assert (Result = Port.Failed);
      end;
   end loop;
   Alias := Native_Memory.Prepare (T'Access, At_Table, RAM, 2);
   pragma Assert (Alias = 3 * 512 + 1 and then T (0) (6) = At_Table + 3 * 4096 + 3);
   pragma Assert (T (2) (0) = RAM + 16#0040_0000_0000_0781#);
   pragma Assert (T (2) (1) = RAM + 16#20_0000# + 16#0060_0000_0000_0701#);
   pragma Assert (T (2) (2) = RAM + 16#40_0000# + 16#0020_0000_0000_07C1#);
   pragma Assert (T (2) (3) = RAM + 16#60_0000# + 16#0060_0000_0000_0741#);
   pragma Assert (T (1) (72) = 0 and then T (1) (80) = 0);
   for I in T (4)'Range loop
      if I in 156 .. 159 then
         pragma Assert (T (4) (I) = 16#0060_0000_00A0_0407# + Unsigned_64 (I) * 4096);
      else
         pragma Assert (T (4) (I) = 0);
      end if;
   end loop;
   pragma Assert (Native_Memory.Prepare (T'Access, At_Table, RAM + 1, 2) = Unsigned_64'Last);
   pragma Assert (Native_Memory.Prepare (T'Access, At_Table + 1, RAM, 2) = Unsigned_64'Last);
   pragma Assert (Native_Memory.Prepare (T'Access, At_Table, RAM, 0) = Unsigned_64'Last);
   pragma Assert
     (Native_Memory.Prepare (T'Access, 16#4041_0000#, 16#4020_0000#, 1) = Unsigned_64'Last);
   Ada.Text_IO.Put_Line ("PASS native UART timeout, completion, FIFO lengths and page permissions");
end Native_Driver_Tests;
