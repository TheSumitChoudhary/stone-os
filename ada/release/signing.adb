with Interfaces.C; use Interfaces.C;
package body Signing is
   procedure Random (Dst : Address; Length : size_t) with
      Import,
      Convention    => C,
      External_Name => "randombytes_buf";
   function Pair (PK, SK, Seed : Address) return int with
      Import,
      Convention    => C,
      External_Name => "crypto_sign_seed_keypair";
   function Detached (Sig, Len, Msg : Address; Size : U64; SK : Address) return int with
      Import,
      Convention    => C,
      External_Name => "crypto_sign_detached";
   procedure Wipe (Dst : Address; Length : size_t) with
      Import,
      Convention    => C,
      External_Name => "sodium_memzero";
   procedure Random_Seed (Seed : out Key) is
   begin
      Random (Seed'Address, 32);
   end Random_Seed;
   function Public_Key (Seed : Key) return Key is
      PK : Key;
      SK : Signature;
   begin
      if Pair (PK'Address, SK'Address, Seed'Address) /= 0 then
         raise Program_Error;
      end if;
      Wipe (SK'Address, 64);
      return PK;
   end Public_Key;
   function Sign (Seed : Key; Message : Bytes) return Signature is
      PK      : Key;
      SK, Sig : Signature;
      Size    : U64;
   begin
      if Pair (PK'Address, SK'Address, Seed'Address) /= 0
        or else
          Detached (Sig'Address, Size'Address, Message'Address, U64 (Message'Length), SK'Address) /=
          0
      then
         raise Program_Error;
      end if;
      Wipe (SK'Address, 64);
      return Sig;
   end Sign;
end Signing;
