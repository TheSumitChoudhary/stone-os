with System.Storage_Elements;
with GENI_UART;
with Native_Boards; use Native_Boards;
package body Board is
   use type U32;
   use type U64;
   Is_Phone, SMC_Shutdown, Can_Report : Boolean := False;
   function Console_Ready return Boolean is (Can_Report);
   function Park_On_Halt return Boolean is (Is_Phone and then not SMC_Shutdown);
   RAM_Base : U64 := 16#4000_0000#;
   function Phone_Port return Boolean is (Is_Phone);
   procedure Park with
      Import,
      Convention    => C,
      External_Name => "stone_native_park",
      No_Return;
   procedure PSCI_Halt (Via_SMC : U64) with
      Import,
      Convention    => C,
      External_Name => "stone_shutdown",
      No_Return;
   function Register_Read (Offset : U32) return U32 is
      V : constant U32 := Read32 (16#A9_C000# + U64 (Offset));
   begin
      Barrier;
      return V;
   end Register_Read;
   procedure Register_Write (Offset, Value : U32) is
   begin
      Barrier;
      Write32 (16#A9_C000# + U64 (Offset), Value);
   end Register_Write;
   package UART is new GENI_UART (Register_Read, Register_Write, 1_000_000);
   Receiver : UART.Receive_State;
   procedure Initialize (Profile, RAM : U64) is
   begin
      Is_Phone     := Profile in Board_Kind'Pos (Alor_UART) | Board_Kind'Pos (Alor_UART_SMC);
      SMC_Shutdown := Profile in Board_Kind'Pos (Virt_SMC) | Board_Kind'Pos (Alor_UART_SMC);
      RAM_Base     := RAM;
      if Is_Phone and then not UART.Open then
         Park;
      end if;
      Can_Report := True;
   end Initialize;
   procedure Stop is
   begin
      if Park_On_Halt then
         Park;
      end if;
      PSCI_Halt (Boolean'Pos (SMC_Shutdown));
   end Stop;
   function Physical
     (A : Address) return U64 is
     (U64 (System.Storage_Elements.To_Integer (A)) - 16#4000_0000# + RAM_Base);
   function Input return U64 is
      Result : UART.Read_Result;
      C      : Character;
   begin
      if Is_Phone then
         loop
            UART.Poll (Receiver, Result, C);
            case Result is
               when UART.Received =>
                  return Character'Pos (C);
               when UART.Failed =>
                  Park;
               when UART.Empty =>
                  null;
            end case;
         end loop;
      end if;
      while (Read32 (16#0900_0018#) and 16) /= 0 loop
         null;
      end loop;
      return U64 (Read32 (16#0900_0000#) and 255);
   end Input;
   procedure Console (Text : String) is
   begin
      for C of Text loop
         if Is_Phone then
            if (C = ASCII.LF and then not UART.Put (ASCII.CR)) or else not UART.Put (C) then
               Park;
            end if;
         else
            while (Read32 (16#0900_0018#) and 32) /= 0 loop
               null;
            end loop;
            Write32 (16#0900_0000#, Character'Pos (C));
         end if;
      end loop;
   end Console;
   procedure Line (Text : String) is
   begin
      Console (Text);
      Console ((1 => ASCII.LF));
   end Line;
   procedure Num (N : U64; Base : Positive := 10) is
      Buf : String (1 .. 64);
      P   : Natural         := Buf'Last;
      V   : U64             := N;
      Hex : constant String := "0123456789abcdef";
   begin
      loop
         Buf (P) := Hex (1 + Natural (V mod U64 (Base)));
         V       := V / U64 (Base);
         exit when V = 0;
         P := P - 1;
      end loop;
      Console (Buf (P .. Buf'Last));
   end Num;
end Board;
