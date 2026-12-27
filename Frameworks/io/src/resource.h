#ifndef IO_RESOURCE_H_6LC0FV3L
#define IO_RESOURCE_H_6LC0FV3L

#if defined(GNUSTEP)
// Linux files have no resource forks: there is no Resource Manager, only its types.
typedef UInt32 ResType;
typedef SInt16 ResID;
#endif

namespace path
{
	bool is_text_clipping (std::string const& path);
	std::string resource (std::string const& path, ResType theType, ResID theID);

} /* path */

#endif /* end of include guard: IO_RESOURCE_H_6LC0FV3L */
