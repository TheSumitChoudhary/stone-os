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
   procedure Run is
      Buf : String (1 .. 32);
      N   : Natural;
      C   : Character;
      E   : U64;
   begin
      Print ("init: native Ada userspace, requesting component check" & ASCII.LF);
      if Call (4, 0) /= 0 then
         Print ("init: component storage unavailable" & ASCII.LF);
      end if;
      Print ("Commands: status, update [IPv4:port], update staged, shutdown" & ASCII.LF);
      loop
         Print ("stone> ");
         N := 0;
         loop
            C := Character'Val (Call (3, 0));
            exit when C = ASCII.LF or C = ASCII.CR;
            if C = ASCII.BS or C = ASCII.DEL then
               if N > 0 then
                  N := N - 1;
               end if;
            elsif Character'Pos (C) in 32 .. 126 then
               Invoke (0, Character'Pos (C));
               if N < Natural'Last then
                  N := N + 1;
               end if;
               if N <= Buf'Length then
                  Buf (N) := C;
               end if;
            end if;
         end loop;
         Print ((1 => ASCII.LF));
         if N = 0 then
            null;
         elsif N > Buf'Length then
            Print ("Unknown command" & ASCII.LF);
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
         end if;
      end loop;
   end Run;
end Shell;
