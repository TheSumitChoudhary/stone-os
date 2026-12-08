package body GENI_UART is
   Status    : constant := 16#40#;
   Main_IRQ  : constant := 16#610#;
   Clear_IRQ : constant := 16#618#;
   TX_Errors : constant := 16#3000_003E#;
   RX_Errors : constant := 16#0300_3E3E#;
   Start     : constant := 2**27;
   -- Four eight-bit FIFO lanes, packed from least to most significant.
   Pack_0 : constant := 14 + (256 + 14) * 1024;
   Pack_1 : constant := (512 + 14) + (768 + 14 + 1) * 1024;

   function Open return Boolean is
      Running_RX : Boolean;
   begin
      -- Firmware owns the clocks and pin routing until the board clock driver
      -- takes over. Only use an already clocked UART in programmed I/O mode.
      if (Read (16#68#) and 16#FF00#) /= 16#0200#
        or else (Read (16#64#) and 1) /= 0
        or else (Read (16#258#) and 1) /= 0
        or else (Read (16#48#) and 1) = 0
        or else (Read (16#4C#) and 1) = 0
        or else (Read (Status) and 1) /= 0
        or else Read (16#800#) /= 0
      then
         return False;
      end if;
      Running_RX := (Read (Status) and 16#1000#) /= 0;
      if Running_RX
        and then
        (Read (16#284#) /= Pack_0
         or else Read (16#288#) /= Pack_1
         or else Read (16#28C#) /= 8
         or else Read (16#254#) /= 0)
      then
         return False;
      end if;
      Write (16#254#, 0);
      Write (16#260#, Pack_0);
      Write (16#264#, Pack_1);
      Write (16#268#, 8);
      Write (16#26C#, 0);
      Write (16#25C#, 2); -- 8N1, ignore CTS.
      Write (16#2A4#, 0);
      if not Running_RX then
         Write (16#284#, Pack_0);
         Write (16#288#, Pack_1);
         Write (16#28C#, 8);
         Write (16#280#, 0);
         Write (16#2A8#, 0);
         Write (16#294#, 160);
         Write (16#648#, RX_Errors or 1);
         Write (16#630#, Start);
      end if;
      return True;
   end Open;

   function Put (C : Character) return Boolean is
      IRQ : Unsigned_32;
   begin
      if (Read (Status) and 1) /= 0 or else Read (16#800#) /= 0 then
         return False;
      end if;
      Write (Clear_IRQ, TX_Errors or 1);
      Write (16#270#, 1);
      Write (16#600#, Start);
      Write (16#700#, Character'Pos (C));
      for I in 1 .. Poll_Limit loop
         IRQ := Read (Main_IRQ);
         if (IRQ and TX_Errors) /= 0 then
            return False;
         elsif (IRQ and 1) /= 0 and then (Read (Status) and 1) = 0 then
            return True;
         end if;
      end loop;
      return False;
   end Put;

   procedure Poll (State : in out Receive_State; Result : out Read_Result; C : out Character) is
      FIFO, Words, Valid : Unsigned_32;
   begin
      C := ASCII.NUL;
      if (Read (16#640#) and RX_Errors) /= 0 then
         State.Count := 0;
         Result      := Failed;
         return;
      end if;
      if State.Count = 0 then
         FIFO  := Read (16#804#);
         Words := FIFO and 16#01FF_FFFF#;
         if Words = 0 then
            Result := Empty;
            return;
         end if;
         Valid := 4;
         if Words = 1 and then (FIFO and 16#8000_0000#) /= 0 then
            Valid := Shift_Right (FIFO, 28) and 7;
            if Valid = 0 then
               Valid := 4;
            elsif Valid > 4 then
               Result := Failed;
               return;
            end if;
         end if;
         State.Count := Natural (Valid);
         State.Word  := Read (16#780#);
      end if;
      C           := Character'Val (State.Word and 255);
      State.Word  := Shift_Right (State.Word, 8);
      State.Count := State.Count - 1;
      Result      := Received;
   end Poll;
end GENI_UART;
