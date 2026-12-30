-- kernel32 for chaperone.cli.windows through LuaJIT's FFI: the Win32 calls behind its `Api`, with paths and text turned
-- between UTF-8 and the UTF-16 Windows takes. Nothing else of chaperone uses the FFI, and nothing here decides
-- anything: each function is one call, or a few, with their structs.
local windows = require("chaperone.cli.windows")

local record kernel32
end

-- Through `require` as a plain function: Teal has no types for LuaJIT's ffi module, and the FFI is untyped anyway.
local ffi = (require as function(string): any)("ffi") as {string: any}

local cdef = ffi.cdef as function(string)
local new = ffi.new as function(string, ...: any): any
local cast = ffi.cast as function(string, any): any
local fstring = ffi.string as function(any, ?integer): string
local sizeof = ffi.sizeof as function(any): integer

local declared = false

local function declare()
	if declared then
		return
	end
	declared = true
	cdef([[
typedef void *HANDLE;
typedef unsigned long DWORD;
typedef int BOOL;
typedef unsigned short WCHAR;
typedef struct { DWORD nLength; void *lpSecurityDescriptor; BOOL bInheritHandle; } SECURITY_ATTRIBUTES;
typedef struct {
	DWORD cb; WCHAR *lpReserved; WCHAR *lpDesktop; WCHAR *lpTitle;
	DWORD dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
	unsigned short wShowWindow, cbReserved2; unsigned char *lpReserved2;
	HANDLE hStdInput, hStdOutput, hStdError;
} STARTUPINFOW;
typedef struct { HANDLE hProcess, hThread; DWORD dwProcessId, dwThreadId; } PROCESS_INFORMATION;
typedef struct {
	unsigned short wProcessorArchitecture, wReserved; DWORD dwPageSize;
	void *lpMinimumApplicationAddress, *lpMaximumApplicationAddress; uintptr_t dwActiveProcessorMask;
	DWORD dwNumberOfProcessors, dwProcessorType, dwAllocationGranularity;
	unsigned short wProcessorLevel, wProcessorRevision;
} SYSTEM_INFO;
typedef struct { DWORD dwLowDateTime, dwHighDateTime; } FILETIME;
typedef struct {
	DWORD dwFileAttributes; FILETIME ftCreationTime, ftLastAccessTime, ftLastWriteTime;
	DWORD nFileSizeHigh, nFileSizeLow, dwReserved0, dwReserved1;
	WCHAR cFileName[260]; WCHAR cAlternateFileName[14];
} WIN32_FIND_DATAW;
int MultiByteToWideChar(unsigned int, DWORD, const char *, int, WCHAR *, int);
int WideCharToMultiByte(unsigned int, DWORD, const WCHAR *, int, char *, int, const char *, BOOL *);
BOOL CreateProcessW(const WCHAR *, WCHAR *, SECURITY_ATTRIBUTES *, SECURITY_ATTRIBUTES *, BOOL, DWORD, void *,
	const WCHAR *, STARTUPINFOW *, PROCESS_INFORMATION *);
HANDLE CreateJobObjectW(SECURITY_ATTRIBUTES *, const WCHAR *);
BOOL AssignProcessToJobObject(HANDLE, HANDLE);
BOOL TerminateJobObject(HANDLE, unsigned int);
DWORD ResumeThread(HANDLE);
DWORD WaitForSingleObject(HANDLE, DWORD);
BOOL GetExitCodeProcess(HANDLE, DWORD *);
BOOL CloseHandle(HANDLE);
HANDLE CreateFileW(const WCHAR *, DWORD, DWORD, SECURITY_ATTRIBUTES *, DWORD, DWORD, HANDLE);
DWORD GetFileAttributesW(const WCHAR *);
BOOL CreateDirectoryW(const WCHAR *, SECURITY_ATTRIBUTES *);
BOOL RemoveDirectoryW(const WCHAR *);
BOOL DeleteFileW(const WCHAR *);
HANDLE FindFirstFileW(const WCHAR *, WIN32_FIND_DATAW *);
BOOL FindNextFileW(HANDLE, WIN32_FIND_DATAW *);
BOOL FindClose(HANDLE);
void GetSystemInfo(SYSTEM_INFO *);
DWORD GetCurrentDirectoryW(DWORD, WCHAR *);
WCHAR *GetEnvironmentStringsW(void);
BOOL FreeEnvironmentStringsW(WCHAR *);
unsigned long long GetTickCount64(void);
void Sleep(DWORD);
DWORD GetLastError(void);
]])
end

local CP_UTF8 = 65001
local INVALID_ATTRIBUTES = 0xFFFFFFFF
local FILE_ATTRIBUTE_DIRECTORY = 0x10
local CREATE_SUSPENDED = 0x4
local CREATE_UNICODE_ENVIRONMENT = 0x400
local CREATE_NO_WINDOW = 0x08000000
local STARTF_USESTDHANDLES = 0x100
local GENERIC_WRITE = 0x40000000
local FILE_SHARE_READ_WRITE = 0x3
local CREATE_ALWAYS = 2
local FILE_ATTRIBUTE_NORMAL = 0x80
local WAIT_TIMEOUT = 0x102
local STILL_ACTIVE = 259
local INFINITE = 0xFFFFFFFF

-- `text` (UTF-8) as a NUL-terminated UTF-16 buffer.
local function wide(C: any, text: string): any
	local c = C as {string: function(...: any): integer}
	local n = c.MultiByteToWideChar(CP_UTF8, 0, text, #text, nil, 0)
	local buf = new("WCHAR[?]", n + 1)
	c.MultiByteToWideChar(CP_UTF8, 0, text, #text, buf, n)
	return buf
end

-- `n` UTF-16 units at `ptr` (all of them up to the NUL when `n` is -1) as UTF-8.
local function narrow(C: any, ptr: any, n: integer): string
	local c = C as {string: function(...: any): integer}
	local size = c.WideCharToMultiByte(CP_UTF8, 0, ptr, n, nil, 0, nil, nil)
	if size <= 0 then
		return ""
	end
	local buf = new("char[?]", size)
	c.WideCharToMultiByte(CP_UTF8, 0, ptr, n, buf, size, nil, nil)
	local text = fstring(buf, size)
	return n == -1 and text:sub(1, -2) or text
end

-- The Api over the real kernel32. Raises on a machine without it.
function kernel32.api(): windows.Api
	declare()
	local C = ffi.C as {string: function(...: any): any}
	local function handle_ok(h: any): boolean
		return h ~= nil and cast("intptr_t", h) ~= cast("intptr_t", -1)
	end
	return {
		ticks = function(): number
			return tonumber(C.GetTickCount64()) as number
		end,
		sleep = function(ms: integer)
			C.Sleep(ms)
		end,
		cwd = function(): string
			local n = C.GetCurrentDirectoryW(0, nil) as integer
			local buf = new("WCHAR[?]", n)
			C.GetCurrentDirectoryW(n, buf)
			return narrow(C, buf, -1)
		end,
		attributes = function(path: string): windows.Entry
			local a = tonumber(C.GetFileAttributesW(wide(C, path))) as integer
			if a == INVALID_ATTRIBUTES then
				return nil
			end
			return { name = path, directory = (math.floor(a / FILE_ATTRIBUTE_DIRECTORY) % 2) == 1 }
		end,
		create_directory = function(path: string): boolean
			return C.CreateDirectoryW(wide(C, path), nil) ~= 0
		end,
		remove_directory = function(path: string): boolean
			return C.RemoveDirectoryW(wide(C, path)) ~= 0
		end,
		delete_file = function(path: string): boolean
			return C.DeleteFileW(wide(C, path)) ~= 0
		end,
		list = function(dir: string): {windows.Entry}
			local out: {windows.Entry} = {}
			local data = new("WIN32_FIND_DATAW") as {string: any}
			local h = C.FindFirstFileW(wide(C, dir .. "/*"), data)
			if not handle_ok(h) then
				return out
			end
			repeat
				local name = narrow(C, data.cFileName, -1)
				if name ~= "." and name ~= ".." then
					local a = tonumber(data.dwFileAttributes) as integer
					out[#out + 1] = { name = name, directory = (math.floor(a / FILE_ATTRIBUTE_DIRECTORY) % 2) == 1 }
				end
			until C.FindNextFileW(h, data) == 0
			C.FindClose(h)
			return out
		end,
		cpus = function(): integer
			local info = new("SYSTEM_INFO") as {string: any}
			C.GetSystemInfo(info)
			return math.floor(tonumber(info.dwNumberOfProcessors) as number)
		end,
		environment = function(): {string}
			local block = C.GetEnvironmentStringsW()
			local out: {string} = {}
			local p = cast("WCHAR *", block) as {integer: integer}
			local i = 0
			while p[i] ~= 0 do
				local j = i
				while p[j] ~= 0 do
					j = j + 1
				end
				out[#out + 1] = narrow(C, (cast("WCHAR *", block) as {any: any}) as integer + i, j - i)
				i = j + 1
			end
			C.FreeEnvironmentStringsW(block)
			return out
		end,
		spawn = function(command_line: string, env: {string}, log?: string): any, any
			local si = new("STARTUPINFOW") as {string: any}
			si.cb = sizeof("STARTUPINFOW")
			local file: any = nil
			local flags = CREATE_SUSPENDED + CREATE_UNICODE_ENVIRONMENT
			if log then
				local sa = new("SECURITY_ATTRIBUTES") as {string: any}
				sa.nLength, sa.bInheritHandle = sizeof("SECURITY_ATTRIBUTES"), 1
				file = C.CreateFileW(
					wide(C, log),
					GENERIC_WRITE,
					FILE_SHARE_READ_WRITE,
					sa,
					CREATE_ALWAYS,
					FILE_ATTRIBUTE_NORMAL,
					nil
				)
				if not handle_ok(file) then
					return nil, "can't write " .. log .. " (error " .. tostring(C.GetLastError()) .. ")"
				end
				si.dwFlags = STARTF_USESTDHANDLES
				si.hStdOutput, si.hStdError, si.hStdInput = file, file, nil
				flags = flags + CREATE_NO_WINDOW
			end
			local pi = new("PROCESS_INFORMATION") as {string: any}
			local block = wide(C, table.concat(env, "\0") .. "\0\0")
			local ok = C.CreateProcessW(nil, wide(C, command_line), nil, nil, 1, flags, block, nil, si, pi)
			if file then
				C.CloseHandle(file)
			end
			if ok == 0 then
				return nil, "error " .. tostring(C.GetLastError())
			end
			-- in its job before it runs a line, so a kill takes whatever it starts too
			local job = C.CreateJobObjectW(nil, nil)
			C.AssignProcessToJobObject(job, pi.hProcess)
			C.ResumeThread(pi.hThread)
			C.CloseHandle(pi.hThread)
			return pi.hProcess, job
		end,
		wait = function(child: any, ms: integer): integer
			local r = tonumber(C.WaitForSingleObject(child, ms < 0 and INFINITE or ms)) as integer
			if r == WAIT_TIMEOUT then
				return nil
			end
			local code = new("DWORD[1]") as {integer: any}
			C.GetExitCodeProcess(child, code)
			local n = math.floor(tonumber(code[0]) as number)
			if n == STILL_ACTIVE then
				return nil
			end
			return n
		end,
		terminate = function(job: any)
			C.TerminateJobObject(job, 1)
		end,
		close = function(child: any, job: any)
			C.CloseHandle(child)
			C.CloseHandle(job)
		end,
	}
end

return kernel32
