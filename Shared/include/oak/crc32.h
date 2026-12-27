#ifndef OAK_CRC32_H_5W8DJ3PL
#define OAK_CRC32_H_5W8DJ3PL

#include <cstddef>
#include <cstdint>

namespace oak
{
	// CRC-32 as zlib, PNG and boost::crc_32_type compute it (polynomial
	// 0x04C11DB7, reflected, starting at and xor'ed with 0xFFFFFFFF), so
	// checksums saved by earlier versions still match.
	struct crc32_t
	{
		void process_bytes (void const* bytes, size_t len)
		{
			static uint32_t const* const table = make_table();

			uint8_t const* p = static_cast<uint8_t const*>(bytes);
			for(size_t i = 0; i < len; ++i)
				_crc = table[(_crc ^ p[i]) & 0xFF] ^ (_crc >> 8);
		}

		uint32_t checksum () const { return _crc ^ 0xFFFFFFFF; }

	private:
		static uint32_t const* make_table ()
		{
			static uint32_t table[256];
			for(uint32_t i = 0; i < 256; ++i)
			{
				uint32_t c = i;
				for(int bit = 0; bit < 8; ++bit)
					c = (c & 1) ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
				table[i] = c;
			}
			return table;
		}

		uint32_t _crc = 0xFFFFFFFF;
	};

} /* oak */

#endif /* end of include guard: OAK_CRC32_H_5W8DJ3PL */
