with Board;
with Devices;
with Interfaces;
with Interfaces.C;
with System;
with System.Storage_Elements;
with Lwip_Layout;
package body Network is
   use Interfaces;
   use System.Storage_Elements;
   use Lwip_Layout;
   subtype Err is Interfaces.C.signed_char;
   use type Err;
   use type System.Address;
   Null_A : constant Address           := System.Null_Address;
   Iface  : Bytes (0 .. N_if_size - 1) := (others => 0) with
      Alignment => 16;
   Ready, Connected, Closed, Failed : Boolean := False;
   PCB                              : Address := System.Null_Address;
   Response                         : Bytes (0 .. 2047);
   Used                             : Natural := 0;

   procedure Init with
      Import,
      Convention    => C,
      External_Name => "lwip_init";
   procedure Timers with
      Import,
      Convention    => C,
      External_Name => "sys_check_timeouts";
   function Add (Net, IP, Mask, Gateway, State, Setup, Input : Address) return Address with
      Import,
      Convention    => C,
      External_Name => "netif_add";
   procedure Up (Net : Address) with
      Import,
      Convention    => C,
      External_Name => "netif_set_up";
   procedure Link_Up (Net : Address) with
      Import,
      Convention    => C,
      External_Name => "netif_set_link_up";
   procedure Default_If (Net : Address) with
      Import,
      Convention    => C,
      External_Name => "netif_set_default";
   function Eth_Input (P, Net : Address) return Err with
      Import,
      Convention    => C,
      External_Name => "ethernet_input";
   function ARP_Output (Net, P, IP : Address) return Err with
      Import,
      Convention    => C,
      External_Name => "etharp_output";
   function Alloc (Layer : Interfaces.C.int; Len : U16; Kind : Interfaces.C.int) return Address with
      Import,
      Convention    => C,
      External_Name => "pbuf_alloc";
   function Fill (P, Data : Address; Len : U16) return Err with
      Import,
      Convention    => C,
      External_Name => "pbuf_take";
   function Copy_Out (P, Data : Address; Len, Offset : U16) return U16 with
      Import,
      Convention    => C,
      External_Name => "pbuf_copy_partial";
   procedure Free (P : Address) with
      Import,
      Convention    => C,
      External_Name => "pbuf_free";
   function New_TCP return Address with
      Import,
      Convention    => C,
      External_Name => "tcp_new";
   function Connect_TCP (P, IP : Address; Port : U16; Callback : Address) return Err with
      Import,
      Convention    => C,
      External_Name => "tcp_connect";
   procedure On_Recv (P, CB : Address) with
      Import,
      Convention    => C,
      External_Name => "tcp_recv";
   procedure On_Error (P, CB : Address) with
      Import,
      Convention    => C,
      External_Name => "tcp_err";
   function Write_TCP (P, Data : Address; Len : U16; Flags : U8) return Err with
      Import,
      Convention    => C,
      External_Name => "tcp_write";
   function Send_TCP (P : Address) return Err with
      Import,
      Convention    => C,
      External_Name => "tcp_output";
   procedure Consumed (P : Address; Len : U16) with
      Import,
      Convention    => C,
      External_Name => "tcp_recved";
   procedure Abort_TCP (P : Address) with
      Import,
      Convention    => C,
      External_Name => "tcp_abort";
   function Close_TCP (P : Address) return Err with
      Import,
      Convention    => C,
      External_Name => "tcp_close";

   function Total (P : Address) return Natural is
      V : U16 with
         Import,
         Address => P + N_pbuf_total;
   begin
      return Natural (V);
   end Total;

   function Link_Output (Net, P : Address) return Err with
      Convention => C;
   function Link_Output (Net, P : Address) return Err is
      pragma Unreferenced (Net);
      Data : Bytes (0 .. 1535);
      N    : constant Natural := Total (P);
   begin
      if N = 0
        or else N > Data'Length
        or else Copy_Out (P, Data'Address, U16 (N), 0) /= U16 (N)
      then
         return -1;
      end if;
      return (if Devices.Transmit (Data (0 .. N - 1)) then 0 else -1);
   end Link_Output;
   function Setup (Net : Address) return Err with
      Convention => C;
   function Setup (Net : Address) return Err is
      Output : Address with
         Import,
         Address => Net + N_output;
      Link : Address with
         Import,
         Address => Net + N_linkoutput;
      Mtu : U16 with
         Import,
         Address => Net + N_mtu;
      Hw : Bytes (0 .. 5) with
         Import,
         Address => Net + N_hwaddr;
      Hw_Len : U8 with
         Import,
         Address => Net + N_hwaddr_len;
      Flags : U8 with
         Import,
         Address => Net + N_flags;
      Name : Bytes (0 .. 1) with
         Import,
         Address => Net + N_name;
   begin
      Output := ARP_Output'Address;
      Link   := Link_Output'Address;
      Mtu    := 1500;
      Hw     := Devices.MAC;
      Hw_Len := 6;
      Flags  := 16#1A#;
      Put_Text (Name, 0, "st");
      return 0;
   end Setup;
   procedure Initialize is
      IP   : aliased U32 := 16#0F02_000A#;
      Mask : aliased U32 := 16#00FF_FFFF#;
      Gate : aliased U32 := 16#0202_000A#;
   begin
      if not Devices.Has_Net then
         return;
      end if;
      Init;
      if Add
          (Iface'Address,
           IP'Address,
           Mask'Address,
           Gate'Address,
           Null_A,
           Setup'Address,
           Eth_Input'Address) /=
        Null_A
      then
         Default_If (Iface'Address);
         Up (Iface'Address);
         Link_Up (Iface'Address);
         Ready := True;
      end if;
   end Initialize;
   procedure Poll is
      Frame : Bytes (0 .. 1535);
      Len   : constant Natural := Devices.Receive (Frame);
      P     : Address;
   begin
      if Len /= 0 then
         P := Alloc (N_raw_layer, U16 (Len), N_pool_type);
         if P /= Null_A
           and then
           (Fill (P, Frame'Address, U16 (Len)) /= 0 or else Eth_Input (P, Iface'Address) /= 0)
         then
            Free (P);
         end if;
      end if;
      Timers;
   end Poll;
   function On_Connect (Arg, P : Address; E : Err) return Err with
      Convention => C;
   function On_Connect (Arg, P : Address; E : Err) return Err is
      pragma Unreferenced (Arg, P);
   begin
      Connected := E = 0;
      Failed    := E /= 0;
      return 0;
   end On_Connect;
   procedure On_Failure (Arg : Address; E : Err) with
      Convention => C;
   procedure On_Failure (Arg : Address; E : Err) is
      pragma Unreferenced (Arg, E);
   begin
      Failed := True;
      PCB    := Null_A;
   end On_Failure;
   function Incoming (Arg, P, Packet : Address; E : Err) return Err with
      Convention => C;
   function Incoming (Arg, P, Packet : Address; E : Err) return Err is
      pragma Unreferenced (Arg);
      N : Natural;
   begin
      if Packet = Null_A then
         Closed := True;
         return 0;
      end if;
      N := Total (Packet);
      if E /= 0 or else N > Response'Length - Used then
         Failed := True;
      elsif N /= 0 then
         if Copy_Out (Packet, Response (Used)'Address, U16 (N), 0) /= U16 (N) then
            Failed := True;
         else
            Used := Used + N;
         end if;
      end if;
      Consumed (P, U16 (N));
      Free (Packet);
      return 0;
   end Incoming;
   procedure Finish is
   begin
      if PCB /= Null_A then
         On_Recv (PCB, Null_A);
         On_Error (PCB, Null_A);
         if Failed or else not Closed or else Close_TCP (PCB) /= 0 then
            Abort_TCP (PCB);
         end if;
         PCB := Null_A;
      end if;
   end Finish;
   function Lower
     (C : Character) return Character is
     (if C in 'A' .. 'Z' then Character'Val (Character'Pos (C) + 32) else C);
   function Parse (Data : out Bytes) return Boolean is
      Pos, Next, Colon, Lo, Hi, Fields, V : Natural := 0;
      Seen                                : Boolean := False;
      function Is_Field (First, Last : Natural; Name : String) return Boolean is
      begin
         if Last - First /= Name'Length then
            return False;
         end if;
         for I in Name'Range loop
            if Lower (Character'Val (Response (First + I - Name'First))) /= Name (I) then
               return False;
            end if;
         end loop;
         return True;
      end Is_Field;
   begin
      if Used < 14
        or else not (Matches (Response, 0, "HTTP/1.0 ") or Matches (Response, 0, "HTTP/1.1 "))
        or else not Matches (Response, 9, "200")
        or else Response (12) not in 13 | 32
      then
         Board.Line ("updates: feed HTTP status is not 200");
         return False;
      end if;
      loop
         Next := Pos;
         while Next + 1 < Used and then not (Response (Next) = 13 and Response (Next + 1) = 10) loop
            Next := Next + 1;
         end loop;
         if Next + 1 >= Used then
            return False;
         end if;
         if Pos = Next then
            Pos := Next + 2;
            exit;
         end if;
         if Pos /= 0 then
            Fields := Fields + 1;
            if Fields > 24 then
               return False;
            end if;
            Colon := Pos;
            while Colon < Next and then Response (Colon) /= 58 loop
               if Response (Colon) not in 33 .. 126 then
                  return False;
               end if;
               Colon := Colon + 1;
            end loop;
            if Colon = Pos
              or else Colon = Next
              or else Is_Field (Pos, Colon, "transfer-encoding")
            then
               return False;
            end if;
            if Is_Field (Pos, Colon, "content-length") then
               if Seen then
                  return False;
               end if;
               Seen := True;
               Lo   := Colon + 1;
               Hi   := Next;
               while Lo < Hi and then Response (Lo) in 9 | 32 loop
                  Lo := Lo + 1;
               end loop;
               while Hi > Lo and then Response (Hi - 1) in 9 | 32 loop
                  Hi := Hi - 1;
               end loop;
               if Lo = Hi then
                  return False;
               end if;
               for I in Lo .. Hi - 1 loop
                  if Response (I) not in 48 .. 57 or else V > Data'Length then
                     return False;
                  end if;
                  V := V * 10 + Natural (Response (I)) - 48;
               end loop;
            end if;
         end if;
         Pos := Next + 2;
      end loop;
      if not Seen or else V /= Data'Length or else Used - Pos /= Data'Length then
         return False;
      end if;
      Data := Response (Pos .. Used - 1);
      return True;
   end Parse;
   function Get (Endpoint : U64; Path : String; Data : out Bytes) return Boolean is
      Start   : constant U64 := Board.Ticks;
      Sent    : Boolean      := False;
      Remote  : aliased Bytes (0 .. 3);
      Port    : constant U16 := U16 (Endpoint and 65535);
      Request : String (1 .. 256);
      N       : Natural      := 0;
      procedure Append (S : String) is
      begin
         Request (N + 1 .. N + S'Length) := S;
         N                               := N + S'Length;
      end Append;
      procedure Append_Number (V : Natural) is
      begin
         if V >= 10 then
            Append_Number (V / 10);
         end if;
         Append ((1 => Character'Val (48 + V mod 10)));
      end Append_Number;
   begin
      if not Ready or else Port = 0 then
         Board.Line ("updates: network unavailable");
         return False;
      end if;
      for I in Remote'Range loop
         Remote (I) := U8 (Shift_Right (Endpoint, 16 + (3 - I) * 8) and 255);
      end loop;
      Append ("GET ");
      Append (Path);
      Append (" HTTP/1.0" & ASCII.CR & ASCII.LF & "Host: ");
      for I in Remote'Range loop
         if I /= 0 then
            Append (".");
         end if;
         Append_Number (Natural (Remote (I)));
      end loop;
      Append (":");
      Append_Number (Natural (Port));
      Append
        (ASCII.CR & ASCII.LF & "Connection: close" & ASCII.CR & ASCII.LF & ASCII.CR & ASCII.LF);
      Used      := 0;
      Connected := False;
      Closed    := False;
      Failed    := False;
      PCB       := New_TCP;
      if PCB = Null_A then
         Board.Line ("updates: feed unavailable");
         return False;
      end if;
      On_Recv (PCB, Incoming'Address);
      On_Error (PCB, On_Failure'Address);
      if Connect_TCP (PCB, Remote'Address, Port, On_Connect'Address) /= 0 then
         Failed := True;
      end if;
      while not (Failed or Closed) loop
         Poll;
         if Connected and then not Sent and then not Failed then
            Failed := Write_TCP (PCB, Request'Address, U16 (N), 1) /= 0 or else Send_TCP (PCB) /= 0;
            Sent   := not Failed;
         end if;
         if Board.Ticks - Start > 3500 then
            Finish;
            Board.Line ("updates: feed request timed out");
            return False;
         end if;
      end loop;
      Finish;
      if Failed then
         Board.Line ("updates: feed unavailable");
         return False;
      end if;
      if not Parse (Data) then
         Board.Line ("updates: invalid feed response");
         return False;
      end if;
      return True;
   end Get;
end Network;
