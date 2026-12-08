with Board;      use Board;
with Interfaces; use Interfaces;
package body Devices is
   Count : constant := 8;
   type Desc is record
      Addr             : U64;
      Len              : U32;
      Flags, Following : U16;
   end record with
      Convention => C;
   type Descriptors is array (0 .. Count - 1) of Desc with
        Volatile_Components;
   type Slots is array (0 .. Count - 1) of U16 with
        Volatile_Components;
   type Avail_Ring is record
      Flags, Index : U16;
      Ring         : Slots;
      Extra        : U16;
   end record with
      Convention => C,
      Volatile;
   type Used_Entry is record
      ID, Length : U32;
   end record with
      Convention => C;
   type Used_Entries is array (0 .. Count - 1) of Used_Entry with
        Volatile_Components;
   type Used_Ring is record
      Flags, Index : U16;
      Ring         : Used_Entries;
      Extra        : U16;
   end record with
      Convention => C,
      Volatile;
   type Queue is limited record
      D    : Descriptors;
      A    : Avail_Ring;
      U    : Used_Ring;
      Seen : U16;
      Base : U64;
      ID   : U32;
   end record with
      Alignment => 16;
   Disk_Q, Rx_Q, Tx_Q  : Queue;
   Disk_Base, Net_Base : U64               := 0;
   Can_Flush, Readonly : Boolean           := False;
   Rx, Tx              : Bytes (0 .. 1547) := (others => 0);
   Mac_Bytes           : Bytes (0 .. 5);
   Packet_Header       : constant          := 12;
   type Request is record
      Kind, Reserved : U32;
      Index          : U64;
   end record with
      Convention => C;
   Req    : aliased Request;
   Status : aliased U8 with
      Volatile;
      -- Static DMA buffers remain valid even if a queue times out and is disabled.
   Data_Buffer : aliased Sector;
   function Setup (Base : U64; Low : U32) return Boolean is
   begin
      if Read32 (Base + 4) /= 2 then
         return False;
      end if;
      Write32 (Base + 16#70#, 0);
      Barrier;
      Write32 (Base + 16#70#, 3);
      Write32 (Base + 16#14#, 1);
      if (Read32 (Base + 16#10#) and 1) = 0 then
         return False;
      end if;
      Write32 (Base + 16#24#, 1);
      Write32 (Base + 16#20#, 1);
      Write32 (Base + 16#24#, 0);
      Write32 (Base + 16#20#, Low);
      Write32 (Base + 16#70#, 11);
      Barrier;
      return (Read32 (Base + 16#70#) and 8) /= 0;
   end Setup;
   procedure Pointer (Reg : U64; P : Address) is
      V : constant U64 := Physical (P);
   begin
      Write32 (Reg, U32 (V and 16#FFFF_FFFF#));
      Write32 (Reg + 4, U32 (Shift_Right (V, 32)));
   end Pointer;
   function Init_Queue (Q : in out Queue; Base : U64; ID : U32) return Boolean is
   begin
      Q.Base    := Base;
      Q.ID      := ID;
      Q.A.Flags := 1;
      Q.A.Index := 0;
      Q.U.Index := 0;
      Q.Seen    := 0;
      Write32 (Base + 16#30#, ID);
      if Read32 (Base + 16#34#) < Count or else Read32 (Base + 16#44#) /= 0 then
         return False;
      end if;
      Write32 (Base + 16#38#, Count);
      Pointer (Base + 16#80#, Q.D'Address);
      Pointer (Base + 16#90#, Q.A'Address);
      Pointer (Base + 16#A0#, Q.U'Address);
      Barrier;
      Write32 (Base + 16#44#, 1);
      return True;
   end Init_Queue;
   procedure Submit (Q : in out Queue) is
   begin
      Q.A.Ring (Natural (Q.A.Index mod Count)) := 0;
      Barrier;
      Q.A.Index := Q.A.Index + 1;
      Barrier;
      Write32 (Q.Base + 16#50#, Q.ID);
   end Submit;
   function Take (Q : in out Queue; Length : out U32) return Boolean is
      Item : Used_Entry;
   begin
      if Q.U.Index = Q.Seen then
         return False;
      end if;
      Barrier;
      Item   := Q.U.Ring (Natural (Q.Seen mod Count));
      Q.Seen := Q.Seen + 1;
      Length := Item.Length;
      return Item.ID = 0;
   end Take;
   function Wait (Q : in out Queue) return Boolean is
      Start : constant U64 := Ticks;
      N     : U32;
   begin
      loop
         if Take (Q, N) then
            return True;
         end if;
         exit when Ticks - Start > 1000;
      end loop;
      Write32 (Q.Base + 16#70#, 128);
      return False;
   end Wait;
   procedure Arm_Rx is
   begin
      Rx_Q.D (0) := (Physical (Rx'Address), Rx'Length, 2, 0);
      Submit (Rx_Q);
   end Arm_Rx;
   procedure Initialize is
      B              : U64;
      Features, Kind : U32;
   begin
      for I in 0 .. 31 loop
         B := 16#0A00_0000# + U64 (I) * 512;
         if Read32 (B) = 16#7472_6976# then
            Kind := Read32 (B + 8);
            Write32 (B + 16#14#, 0);
            Features := Read32 (B + 16#10#);
            if Kind = 2
              and then Disk_Base = 0
              and then Setup (B, Features and 16#220#)
              and then Init_Queue (Disk_Q, B, 0)
              and then Read32 (B + 256) = 8
              and then Read32 (B + 260) = 0
            then
               Disk_Base := B;
               Can_Flush := (Features and 512) /= 0;
               Readonly  := (Features and 32) /= 0;
               Write32 (B + 16#70#, 15);
            elsif Kind = 1
              and then Net_Base = 0
              and then (Features and 32) /= 0
              and then Setup (B, 32)
              and then Init_Queue (Rx_Q, B, 0)
              and then Init_Queue (Tx_Q, B, 1)
            then
               Net_Base := B;
               for J in Mac_Bytes'Range loop
                  Mac_Bytes (J) :=
                    U8 (Shift_Right (Read32 (B + 256 + U64 ((J / 4) * 4)), (J mod 4) * 8) and 255);
               end loop;
               Write32 (B + 16#70#, 15);
               Arm_Rx;
            end if;
         end if;
      end loop;
   end Initialize;
   function Has_Disk return Boolean is (Disk_Base /= 0);
   function Has_Net return Boolean is (Net_Base /= 0);
   function MAC return MAC_Address is (Mac_Bytes);
   function Block_IO (Op : U32; Index : Natural) return Boolean is
      Last : Natural := 1;
   begin
      if not Has_Disk or else Index >= 8 or else (Op = 1 and Readonly) then
         return False;
      end if;
      Req          := (Op, 0, U64 (Index));
      Status       := 255;
      Disk_Q.D (0) := (Physical (Req'Address), 16, 1, 1);
      if Op /= 4 then
         Disk_Q.D (1) := (Physical (Data_Buffer'Address), 512, (if Op = 0 then 3 else 1), 2);
         Last         := 2;
      end if;
      Disk_Q.D (Last) := (Physical (Status'Address), 1, 2, 0);
      Submit (Disk_Q);
      if not Wait (Disk_Q) then
         Disk_Base := 0;
         return False;
      end if;
      return Status = 0;
   end Block_IO;
   function Read_Sector (Index : Natural; Data : out Sector) return Boolean is
   begin
      if not Block_IO (0, Index) then
         return False;
      end if;
      Data := Data_Buffer;
      return True;
   end Read_Sector;
   function Write_Sector (Index : Natural; Data : Sector) return Boolean is
   begin
      Data_Buffer := Data;
      return Block_IO (1, Index);
   end Write_Sector;
   function Supports_Flush return Boolean is (Has_Disk and then Can_Flush);
   function Flush return Boolean is (Can_Flush and then Block_IO (4, 0));
   function Receive (Data : out Bytes) return Natural is
      N   : U32;
      Len : Natural := 0;
   begin
      if not Has_Net or else not Take (Rx_Q, N) then
         return 0;
      end if;
      if N in Packet_Header + 1 .. U32 (Natural'Min (Rx'Length, Data'Length + Packet_Header)) then
         Len                                       := Natural (N) - Packet_Header;
         Data (Data'First .. Data'First + Len - 1) := Rx (Packet_Header .. Natural (N) - 1);
      end if;
      Arm_Rx;
      return Len;
   end Receive;
   function Transmit (Data : Bytes) return Boolean is
   begin
      if not Has_Net or else Data'Length > Tx'Length - Packet_Header then
         return False;
      end if;
      Tx (Packet_Header .. Packet_Header + Data'Length - 1) := Data;
      Tx_Q.D (0) := (Physical (Tx'Address), U32 (Data'Length + Packet_Header), 0, 0);
      Submit (Tx_Q);
      if not Wait (Tx_Q) then
         Net_Base := 0;
         return False;
      end if;
      return True;
   end Transmit;
end Devices;
