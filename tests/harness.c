/* Offline test for the career menu patch in the client wrapper.
 * Run with the current directory set to a folder that has
 * czero/cl_dlls/client.so (the real client) and czero/addons/cs2_crosshair/.
 * argv[1] = path of the wrapper client.so to test.
 * Build: gcc -m32 -O1 -no-pie -fno-pie -nostdlib -nostartfiles -fno-stack-protector -o harness harness.c
 *        /usr/lib32/libc.so.6 -Wl,--dynamic-linker=/lib/ld-linux.so.2
 */
extern void *dlopen(const char *file, int mode);
extern void *dlsym(void *handle, const char *name);
extern char *dlerror(void);
typedef struct { const char *dli_fname; void *dli_fbase; const char *dli_sname; void *dli_saddr; } Dl_info;
extern int dladdr(const void *addr, Dl_info *info);
extern int printf(const char *format, ...);
extern void *calloc(unsigned int n, unsigned int size);
extern void *fopen(const char *path, const char *mode);
extern char *fgets(char *text, int size, void *stream);
extern int fclose(void *stream);
extern int sscanf(const char *text, const char *format, ...);
extern void exit(int code);

#define RTLD_NOW 2
#define RTLD_NOLOAD 4

typedef void (*F_fn)(void **table);
typedef void (*menu_command_fn)(void *self, const char *command);

static int fails;

static void check(int ok, const char *what)
{
	printf("%s: %s\n", ok ? "PASS" : "FAIL", what);
	if (!ok)
		fails++;
}

static void show_perms(unsigned long addr)
{
	void *f = fopen("/proc/self/maps", "r");
	char line[512];
	while (f && fgets(line, sizeof(line), f)) {
		unsigned long lo, hi;
		char perms[8];
		if (sscanf(line, "%lx-%lx %7s", &lo, &hi, perms) == 3 && addr >= lo && addr < hi) {
			printf("page perms at %lx: %s\n", addr, perms);
			check(perms[1] == '-', "vtable page is read-only again");
		}
	}
	if (f)
		fclose(f);
}

static int run(int argc, char **argv)
{
	void *wrap = dlopen(argv[1], RTLD_NOW);
	check(wrap != 0, "wrapper loads");
	if (!wrap) {
		printf("%s\n", dlerror());
		return 1;
	}
	void **table = calloc(512, sizeof(void *));
	/* The Steam client F reads table[0] as the engine destination table. */
	table[0] = calloc(128, sizeof(void *));
	((F_fn)dlsym(wrap, "F"))(table);

	void *real = dlopen("czero/cl_dlls/client.so", RTLD_NOW | RTLD_NOLOAD);
	check(real != 0, "real client is loaded");
	if (!real)
		return 1;
	Dl_info info, slotInfo;
	dladdr(dlsym(real, "F"), &info);
	char *base = info.dli_fbase;

	static const struct { unsigned int vtable, stock; const char *name; } menus[] = {
		{0x0017fbb8, 0x000840c0, "round end menu"},
		{0x0017f344, 0x00082610, "match end menu"},
	};
	for (int i = 0; i < 2; i++) {
		menu_command_fn *slot = (menu_command_fn *)(base + menus[i].vtable + 8 + 0x160);
		printf("%s slot = %p (stock %p)\n", menus[i].name, (void *)*slot, base + menus[i].stock);
		check((char *)*slot != base + menus[i].stock, "slot changed");
		check(dladdr((void *)*slot, &slotInfo) && slotInfo.dli_fbase != info.dli_fbase,
			"slot points into the wrapper");
		/* A null "this": if the real function ran, the test would crash. */
		(*slot)(0, "Cancel");
		(*slot)(0, "cancel");
		(*slot)(0, "Ok");
		(*slot)(0, "OK");
		check(1, "Cancel and Ok are ignored (no crash)");
		show_perms((unsigned long)slot);
	}
	printf("%s\n", fails ? "TEST FAILED" : "TEST PASSED");
	return fails;
}

/* The same start code as glibc crt1.o (i386): a full libc start-up. */
extern int __libc_start_main(int (*main)(int, char **, char **), int argc, char **argv,
	void (*init)(void), void (*fini)(void), void (*rtld_fini)(void), void *stack_end);

int main(int argc, char **argv, char **envp)
{
	(void)envp;
	return run(argc, argv);
}

__asm__(
	".globl _start\n"
	"_start:\n"
	"  xor %ebp, %ebp\n"
	"  pop %esi\n"
	"  mov %esp, %ecx\n"
	"  and $-16, %esp\n"
	"  push %eax\n"
	"  push %esp\n"
	"  push %edx\n"
	"  push $0\n"
	"  push $0\n"
	"  push %ecx\n"
	"  push %esi\n"
	"  push $main\n"
	"  call __libc_start_main\n"
	"  hlt\n");
