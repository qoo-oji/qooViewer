#!/usr/bin/env python3
"""インデックスストアから、全ユニットの全シンボル出現を TSV で書き出す。

使い方: dump_index.py <DataStore のパス> <出力 tsv>
列: module, main_file, file, line, col, roles, sym_kind, sym_subkind, sym_lang, name, usr, relations(USR 名前 | …)
"""
import ctypes, ctypes.util, os, subprocess, sys

tc = subprocess.check_output(["xcode-select", "-p"], text=True).strip()
lib = ctypes.CDLL(os.path.join(tc, "Toolchains/XcodeDefault.xctoolchain/usr/lib/libIndexStore.dylib"))


class StrRef(ctypes.Structure):
    _fields_ = [("data", ctypes.c_char_p), ("length", ctypes.c_size_t)]

    def s(self):
        if not self.data:
            return ""
        return ctypes.string_at(self.data, self.length).decode("utf-8", "replace")


vp = ctypes.c_void_p
errp = ctypes.POINTER(vp)


def fn(name, res, *args):
    f = getattr(lib, name)
    f.restype = res
    f.argtypes = list(args)
    return f


store_create = fn("indexstore_store_create", vp, ctypes.c_char_p, errp)
units_apply = fn("indexstore_store_units_apply_f", ctypes.c_bool, vp, ctypes.c_uint, vp,
                 ctypes.CFUNCTYPE(ctypes.c_bool, vp, StrRef))
UNIT_CB = ctypes.CFUNCTYPE(ctypes.c_bool, vp, StrRef)
units_apply.argtypes = [vp, ctypes.c_uint, vp, UNIT_CB]
unit_reader_create = fn("indexstore_unit_reader_create", vp, vp, ctypes.c_char_p, errp)
unit_reader_dispose = fn("indexstore_unit_reader_dispose", None, vp)
unit_main_file = fn("indexstore_unit_reader_get_main_file", StrRef, vp)
unit_module = fn("indexstore_unit_reader_get_module_name", StrRef, vp)
DEP_CB = ctypes.CFUNCTYPE(ctypes.c_bool, vp, vp)
unit_deps_apply = fn("indexstore_unit_reader_dependencies_apply_f", ctypes.c_bool, vp, vp, DEP_CB)
dep_kind = fn("indexstore_unit_dependency_get_kind", ctypes.c_int, vp)
dep_name = fn("indexstore_unit_dependency_get_name", StrRef, vp)
dep_path = fn("indexstore_unit_dependency_get_filepath", StrRef, vp)
record_reader_create = fn("indexstore_record_reader_create", vp, vp, ctypes.c_char_p, errp)
record_reader_dispose = fn("indexstore_record_reader_dispose", None, vp)
OCC_CB = ctypes.CFUNCTYPE(ctypes.c_bool, vp, vp)
occ_apply = fn("indexstore_record_reader_occurrences_apply_f", ctypes.c_bool, vp, vp, OCC_CB)
occ_symbol = fn("indexstore_occurrence_get_symbol", vp, vp)
occ_roles = fn("indexstore_occurrence_get_roles", ctypes.c_uint64, vp)
occ_linecol = fn("indexstore_occurrence_get_line_col", None, vp,
                 ctypes.POINTER(ctypes.c_uint), ctypes.POINTER(ctypes.c_uint))
sym_name = fn("indexstore_symbol_get_name", StrRef, vp)
sym_usr = fn("indexstore_symbol_get_usr", StrRef, vp)
sym_kind = fn("indexstore_symbol_get_kind", ctypes.c_int, vp)
sym_subkind = fn("indexstore_symbol_get_subkind", ctypes.c_int, vp)
sym_lang = fn("indexstore_symbol_get_language", ctypes.c_int, vp)

REL_CB = ctypes.CFUNCTYPE(ctypes.c_bool, vp, vp)
occ_rel_apply = fn("indexstore_occurrence_relations_apply_f", ctypes.c_bool, vp, vp, REL_CB)
rel_roles = fn("indexstore_symbol_relation_get_roles", ctypes.c_uint64, vp)
rel_symbol = fn("indexstore_symbol_relation_get_symbol", vp, vp)
REL_CHILDOF, REL_CALLEDBY, REL_CONTAINEDBY, REL_ACCESSOROF = 1 << 9, 1 << 13, 1 << 16, 1 << 15

DEP_RECORD = 2

store_path, out_path = sys.argv[1], sys.argv[2]
err = vp()
store = store_create(store_path.encode(), ctypes.byref(err))
assert store, "store open failed"

unit_names = []
units_apply(store, 0, None, UNIT_CB(lambda ctx, n: (unit_names.append(n.s()), True)[1]))

seen_records = set()
rows = 0
with open(out_path, "w") as out:
    for un in unit_names:
        ur = unit_reader_create(store, un.encode(), ctypes.byref(err))
        if not ur:
            continue
        module = unit_module(ur).s()
        main = unit_main_file(ur).s()
        recs = []

        def on_dep(ctx, d):
            if dep_kind(d) == DEP_RECORD:
                recs.append((dep_name(d).s(), dep_path(d).s()))
            return True

        unit_deps_apply(ur, None, DEP_CB(on_dep))
        unit_reader_dispose(ur)
        for rname, fpath in recs:
            key = (rname, fpath)
            if key in seen_records:
                continue
            seen_records.add(key)
            rr = record_reader_create(store, rname.encode(), ctypes.byref(err))
            if not rr:
                continue

            def on_occ(ctx, o):
                global rows
                s = occ_symbol(o)
                ln, col = ctypes.c_uint(), ctypes.c_uint()
                occ_linecol(o, ctypes.byref(ln), ctypes.byref(col))
                cont = []

                def on_rel(ctx, r):
                    if rel_roles(r) & (REL_CALLEDBY | REL_CONTAINEDBY | REL_CHILDOF | REL_ACCESSOROF):
                        rs = rel_symbol(r)
                        cont.append(sym_usr(rs).s() + " " + sym_name(rs).s())
                    return True

                occ_rel_apply(o, None, REL_CB(on_rel))
                out.write("\t".join([module, main, fpath, str(ln.value), str(col.value),
                                     str(occ_roles(o)), str(sym_kind(s)), str(sym_subkind(s)),
                                     str(sym_lang(s)), sym_name(s).s().replace("\t", " "),
                                     sym_usr(s).s(), " | ".join(cont).replace("\t", " ")]) + "\n")
                rows += 1
                return True

            occ_apply(rr, None, OCC_CB(on_occ))
            record_reader_dispose(rr)
print(f"units={len(unit_names)} records={len(seen_records)} occurrences={rows}")
