with Native_Boards; use Native_Boards;
package body Native_Memory is
   function Prepare
     (T                             : access Tables;
      Physical_Tables, RAM, Profile : Unsigned_64) return Unsigned_64
   is
      Block       : constant         := 2**21;
      Kernel_RX   : constant         := 16#0040_0000_0000_0781#;
      Kernel_RW   : constant         := 16#0060_0000_0000_0701#;
      User_RX     : constant         := 16#0020_0000_0000_07C1#;
      User_RW     : constant         := 16#0060_0000_0000_0741#;
      Device_RW   : constant         := 16#0060_0000_0000_0405#;
      Directory   : constant Natural := Natural (RAM / 2**30 mod 512);
      Entry_No    : constant Natural := Natural (RAM / Block mod 512);
      Alias_Table : Natural;
      function Pointer
        (Index : Natural) return Unsigned_64 is
        (Physical_Tables + Unsigned_64 (Index) * 4096 + 3);
   begin
      if RAM mod Block /= 0
        or else RAM > 2**39 - 4 * Block
        or else Physical_Tables mod 4096 /= 0
        or else Physical_Tables < RAM + 16#80000#
        or else Physical_Tables > RAM + 2 * Block - 5 * 4096
        or else Profile not in 1 .. Board_Kind'Pos (Board_Kind'Last)
      then
         return Unsigned_64'Last;
      end if;
      T.all     := (others => (others => 0));
      T (0) (0) := Pointer (1);
      T (0) (1) := Pointer (2);
      T (2) (0) := RAM or Kernel_RX;
      T (2) (1) := (RAM + Block) or Kernel_RW;
      T (2) (2) := (RAM + 2 * Block) or User_RX;
      T (2) (3) := (RAM + 3 * Block) or User_RW;
      if Profile in Board_Kind'Pos (Virt) | Board_Kind'Pos (Virt_SMC) then
         T (1) (72) := 16#0900_0000# or Device_RW;
         T (1) (80) := 16#0A00_0000# or Device_RW;
      else
         -- The Qualcomm port gets four privileged device pages for the UART.
         T (1) (5) := Pointer (4);
         for I in 156 .. 159 loop
            T (4) (I) := (16#00A0_0000# + Unsigned_64 (I) * 4096) or Device_RW or 2;
         end loop;
      end if;
      if RAM = 16#4000_0000# then
         return 0;
      elsif Directory < 2 then
         Alias_Table := Directory + 1;
      else
         Alias_Table       := 3;
         T (0) (Directory) := Pointer (3);
      end if;
      if T (Alias_Table) (Entry_No) /= 0 then
         return Unsigned_64'Last;
      end if;
      T (Alias_Table) (Entry_No) := RAM or Kernel_RX;
      return Unsigned_64 (Alias_Table * 512 + Entry_No + 1);
   end Prepare;
end Native_Memory;
