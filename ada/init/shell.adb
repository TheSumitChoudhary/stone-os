with Stone_Types; use Stone_Types;
package body Shell is
   use type U64;
   function Call (Op, Arg : U64) return U64 with
      Import,
      Convention    => C,
      External_Name => "stone_syscall";
   procedure Invoke (Op, Arg : U64) is
      Ignored : constant U64 := Call (Op, Arg);
   begin
      null;
   end Invoke;
   procedure Print (S : String) is
   begin
      for C of S loop
         Invoke (0, Character'Pos (C));
      end loop;
   end Print;
   function Endpoint (S : String) return U64 is
      Gateway            : constant U64 := 16#0A00_0202#;
      IP                 : U64          := 0;
      V                  : U64          := 0;
      Parts, Digits_Read : Natural      := 0;
      Port               : Boolean      := False;
   begin
      for C of S loop
         case C is
            when '0' .. '9' =>
               V           := 10 * V + Character'Pos (C) - 48;
               Digits_Read := Digits_Read + 1;
               if V > 65535 then
                  return 0;
               end if;
            when '.' | ':' =>
               if Port or else Digits_Read = 0 or else V > 255 then
                  return 0;
               end if;
               IP          := 256 * IP + V;
               Parts       := Parts + 1;
               V           := 0;
               Digits_Read := 0;
               if C = ':' then
                  if Parts /= 4 then
                     return 0;
                  end if;
                  Port := True;
               elsif Parts >= 4 then
                  return 0;
               end if;
            when others =>
               return 0;
         end case;
      end loop;
      if Digits_Read = 0 or else V = 0 then
         return 0;
      end if;
      if not Port then
         if Parts /= 0 then
            return 0;
         end if;
         IP := Gateway;
      end if;
      return IP * 65536 + V;
   end Endpoint;
   procedure Read_Line (Buf : out String; N : out Natural; Skip_LF : in out Boolean) is
      C : Character;
      procedure Erase is
      begin
         if N > 0 then
            if N <= Buf'Length then
               Print (ASCII.BS & " " & ASCII.BS);
            end if;
            N := N - 1;
         end if;
      end Erase;
   begin
      N := 0;
      loop
         C := Character'Val (Call (3, 0));
         if Skip_LF and then C = ASCII.LF then
            Skip_LF := False;
         else
            Skip_LF := False;
            case C is
               when ASCII.LF | ASCII.CR =>
                  Skip_LF := C = ASCII.CR;
                  exit;
               when ASCII.ETX =>
                  Print ("^C");
                  N := 0;
                  exit;
               when ASCII.NAK =>
                  N := Natural'Min (Buf'Length, N);
                  while N > 0 loop
                     Erase;
                  end loop;
               when ASCII.BS | ASCII.DEL =>
                  Erase;
               when ASCII.HT | ' ' .. '~' =>
                  if N < Natural'Last then
                     N := N + 1;
                  end if;
                  if N <= Buf'Length then
                     if C = ASCII.HT then
                        C := ' ';
                     end if;
                     Buf (Buf'First + (N - 1)) := C;
                     Invoke (0, Character'Pos (C));
                  end if;
               when others =>
                  null;
            end case;
         end if;
      end loop;
      Print ((1 => ASCII.LF));
   end Read_Line;

   procedure Normalize (Buf : in out String; N : in out Natural) is
      Count : Natural := 0;
      Space : Boolean := False;
      C     : Character;
   begin
      for I in 1 .. N loop
         C := Buf (I);
         if C = ' ' then
            Space := Count /= 0;
         else
            if Space then
               Count       := Count + 1;
               Buf (Count) := ' ';
               Space       := False;
            end if;
            Count := Count + 1;
            if C in 'A' .. 'Z' then
               C := Character'Val (Character'Pos (C) + Character'Pos ('a') - Character'Pos ('A'));
            end if;
            Buf (Count) := C;
         end if;
      end loop;
      N := Count;
   end Normalize;

   procedure Help is
   begin
      Print ("status - show the active component generation and message" & ASCII.LF);
      Print
        ("update - download an approved component; optionally supply a port or IPv4:port" &
         ASCII.LF);
      Print ("update staged - install an approved component from local storage" & ASCII.LF);
      Print ("shutdown - shut down Stone OS" & ASCII.LF);
      Print ("Ctrl-C cancels input. Ctrl-U clears the line." & ASCII.LF);
   end Help;

   procedure Run is
      Buf     : String (1 .. 64);
      N       : Natural;
      E       : U64;
      Skip_LF : Boolean := False;
   begin
      Print ("init: native Ada userspace, requesting component check" & ASCII.LF);
      if Call (4, 0) /= 0 then
         Print ("init: component storage unavailable" & ASCII.LF);
      end if;
      Print ("Commands: help, status, update [IPv4:port], update staged, shutdown" & ASCII.LF);
      loop
         Print ("stone> ");
         Read_Line (Buf, N, Skip_LF);
         if N <= Buf'Length then
            Normalize (Buf, N);
         end if;
         if N = 0 then
            null;
         elsif N > Buf'Length then
            Print ("Unknown command" & ASCII.LF);
            Print ("Input is too long. Type help for available commands." & ASCII.LF);
         elsif Buf (1 .. N) = "help" then
            Help;
         elsif Buf (1 .. N) = "status" then
            Invoke (4, 0);
         elsif Buf (1 .. N) = "shutdown" then
            Invoke (2, 0);
         elsif Buf (1 .. N) = "update staged" then
            Invoke (1, 0);
         elsif Buf (1 .. N) = "update" then
            Invoke (5, 16#0A00_0202# * 65536 + 8080);
         elsif N >= 7 and then Buf (1 .. 7) = "update " then
            E := Endpoint (Buf (8 .. N));
            if E = 0 then
               Print ("Use update [port or IPv4:port]" & ASCII.LF);
            else
               Invoke (5, E);
            end if;
         else
            Print ("Unknown command" & ASCII.LF);
            Print ("Type help for available commands." & ASCII.LF);
         end if;
      end loop;
   end Run;
end Shell;
