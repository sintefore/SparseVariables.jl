"""
    IndexedVarArray{V,N,T}

    Structure for holding an optimization variable with a sparse structure with extra indexing

The full type is `IndexedVarArray{V,N,T,F,S}`, where `F` is the type of the
function that creates the variables and `S` the type of the tuple of index sets,
so that inserting and checking indices is type-stable. Dispatch on
`IndexedVarArray{V,N,T}` is unaffected.
"""
struct IndexedVarArray{V<:AbstractVariableRef,N,T,F,S<:Tuple} <:
       AbstractSparseArray{V,N}
    f::F
    data::Dictionary{T,V}
    # The names are only known at run time (from the macro), so they are not
    # part of the array's type; the index sets are.
    index_names::NamedTuple{<:Any,S}
    index_cache::Vector{Dictionary}
end

function IndexedVarArray{V,N,T}(
    f::F,
    data::Dictionary{T,V},
    index_names::NamedTuple{<:Any,S},
    index_cache::Vector{Dictionary},
) where {V,N,T,F,S}
    return IndexedVarArray{V,N,T,F,S}(f, data, index_names, index_cache)
end

struct SafeInsert end
struct UnsafeInsert end

_data(sa::IndexedVarArray) = sa.data
# Shown without the function and index-set types (as before these were type
# parameters).
function _summary_type(::IndexedVarArray{V,N,T}) where {V,N,T}
    return IndexedVarArray{V,N,T}
end
_keytype(::Type{<:IndexedVarArray{V,N,T}}) where {V,N,T} = T

already_defined(var, index) = haskey(_data(var), index)

valid_index(var, index) = _all_in(index, _index_sets(var))

# The index sets as a tuple (`Tuple(index_names)` is not inferred, the names
# being unknown).
function _index_sets(var::IndexedVarArray{V,N,T,F,S}) where {V,N,T,F,S}
    return ntuple(i -> getfield(var.index_names, i), Val(N))::S
end

# Recursion over the tuples, so that each `∈` is called on concrete types.
_all_in(::Tuple{}, ::Tuple{}) = true
function _all_in(index::Tuple, sets::Tuple)
    return first(index) ∈ first(sets) &&
           _all_in(Base.tail(index), Base.tail(sets))
end
_all_in(::Tuple, ::Tuple{}) = true  # extra indices are not checked (as before)
_all_in(::Tuple{}, ::Tuple) = false  # too few indices

# Key type of the index cache at position `t` (binary encoding of the fixed
# positions, see `_get_cache_index`).
function _cache_keytype(::Type{T}, N, t::Integer) where {T}
    fts = fieldtypes(T)
    return Tuple{
        (fts[i] for (i, c) in enumerate(last(bitstring(t), N)) if c == '1')...,
    }
end

# Unrolled over the cache positions, so that `empty!` is called on the concrete
# cache types.
@generated function clear_cache!(var::IndexedVarArray{V,N,T}) where {V,N,T}
    ex = Expr(:block, :(c = var.index_cache))
    for t in 1:(2^N)
        K = _cache_keytype(T, N, t)
        push!(
            ex.args,
            :(isassigned(c, $t) && empty!(c[$t]::Dictionary{$K,Vector{$T}})),
        )
    end
    push!(ex.args, :(return nothing))
    return ex
end

# `Vararg{Any,K}`: specialise on the number and types of the indices (`index...`
# alone is not specialised when only passed on, as in `--trim` builds).

"""
    insertvar!(var::IndexedVarArray{V,N,T}, index...)

Insert a new variable with the given index only after checking if keys are valid and not already defined.
"""
function insertvar!(
    var::IndexedVarArray{V,N,T},
    index::Vararg{Any,K},
) where {V,N,T,K}
    return insertvar!(var, SafeInsert(), index...)
end
function insertvar!(
    var::IndexedVarArray{V,N,T},
    ::SafeInsert,
    index::Vararg{Any,K},
) where {V,N,T,K}
    !valid_index(var, index) && throw(BoundsError(var, index))# "Not a valid index for $(var.name): $index"g
    # lazy"": the index is only printed if the error is shown (printing values
    # of any type is not trim-safe)
    already_defined(var, index) && error(lazy"$index already defined for array")
    var[index] = var.f(index...)
    clear_cache!(var)
    return var[index]
end

function insertvar!(
    var::IndexedVarArray{V,N,T},
    ::UnsafeInsert,
    index::Vararg{Any,K},
) where {V,N,T,K}
    clear_cache!(var)
    return var[index] = var.f(index...)
end

"""
    unsafe_insertvar!(var::indexedVarArray{V,N,T}, index...)

Insert a new variable with the given index without checking if the index is valid or
 already assigned.
"""
function unsafe_insertvar!(
    var::IndexedVarArray{V,N,T},
    index::Vararg{Any,K},
) where {V,N,T,K}
    return insertvar!(var, UnsafeInsert(), index...)
end

"""
    unsafe_insertvars!(var::IndexedVarArray{V,N,T}, indices)

Insert a new variable for each index tuple in `indices` at once, without checking if the
indices are valid or already assigned, as [`unsafe_insertvar!`](@ref) does for one. The
variables are made in the order of `indices` and added in one step, which is faster than
inserting them one by one. Returns `var`.

An index that is already in `var` gets a new variable, as with `unsafe_insertvar!`. An index
that occurs twice in `indices` throws an `IndexError` (after the variables are made).
"""
function unsafe_insertvars!(var::IndexedVarArray{V,N,T}, indices) where {V,N,T}
    merge!(var.data, Dictionary{T,V}(indices, [var.f(i...) for i in indices]))
    clear_cache!(var)
    return var
end

function build_cache!(cache, pat, sa::IndexedVarArray{V,N,T}) where {V,N,T}
    if isempty(cache)
        for v in keys(sa)
            vred = _project_fixed(v, typeof(pat))
            nv = get!(cache, vred, T[])
            push!(nv, v)
        end
    end
    return cache
end

# Minimum number of entries before the index cache is used; below this a
# linear scan is assumed cheaper. Tune with set_cache_cutoff! or calibrate with
# benchmark/cutoff_benchmark.jl.
_CACHE_CUTOFF::Int = 100

"""
    set_cache_cutoff!(n::Int)

Set the minimum number of entries in an `IndexedVarArray` at which
selection switches from a linear scan to the pre-built
index cache.  Smaller values favour caching; larger values favour the linear
scan for small arrays.  Default: `100`.
"""
set_cache_cutoff!(n::Int) = (global _CACHE_CUTOFF = n; nothing)

# Cacheable: only colons and fixed values, and at least one fixed value. An
# all-colon pattern matches every key; its cache position would be 0 (see
# `_get_cache_index`), outside the cache vector.
@generated function _is_cacheable_pattern(::Type{P}) where {P<:Tuple}
    fts = fieldtypes(P)
    cacheable =
        all(t == Colon || isfixed(t) for t in fts) &&
        any(t != Colon for t in fts)
    return :($cacheable)
end

function _select_cached(
    sa::IndexedVarArray{V,N,T},
    pat,
)::Vector{T} where {V,N,T}
    length(_data(sa)) < _CACHE_CUTOFF &&
        return _select_keys(T, keys(_data(sa)), pat)
    _is_cacheable_pattern(typeof(pat)) ||
        return _select_keys(T, keys(_data(sa)), pat)
    cache = _getcache(sa, pat)::Dictionary{_decode_nonslices(sa, pat),Vector{T}}
    build_cache!(cache, pat, sa)
    vals = _project_fixed(pat, typeof(pat))
    return get!(cache, vals, T[])
end

struct Dim{N} end
bin2int(v) = bin2int(v, Dim{length(v)}())
@generated function bin2int(v, ::Dim{N}) where {N}
    w = reverse([2^(i - 1) for i in 1:N])
    return :(dot($w, v))
end
"""
    _get_cache_index(::P)

Return the position in the cache array computed from the pattern (Tuple), using the types only.
Non-colons count as 1, colons as 0, which are binary encoded to an integer.
"""
@generated function _get_cache_index(::P) where {P}
    tf = Tuple(ti != Colon for ti in fieldtypes(P))
    i = bin2int(tf)
    return :($i)
end

function _decode_nonslices(::IndexedVarArray{V,N,T}, v::Integer) where {V,N,T}
    return _cache_keytype(T, N, v)
end

"""
    _decode_nonslices(::IndexedVarArray{V,N,T}, ::P)

Reconstruct types of a pattern from the array types and the pattern type
"""
@generated function _decode_nonslices(
    ::IndexedVarArray{V,N,T},
    ::P,
) where {V,N,T,P}
    fts = fieldtypes(T)
    fts2 = fieldtypes(P)
    t = Tuple{(fts[i] for (i, v) in enumerate(fts2) if v != Colon)...}
    return :($t)
end

function _getcache(sa::IndexedVarArray{V,N,T}, pat::P) where {V,N,T,P}
    t = _get_cache_index(pat)
    if isassigned(sa.index_cache, t)
        return sa.index_cache[t]
    else
        sa.index_cache[t] = Dictionary{_decode_nonslices(sa, pat),Vector{T}}()
    end
    return sa.index_cache[t]
end

# Extension for standard JuMP macros
function Containers.container(
    f::F,
    indices,
    D::Type{IndexedVarArray},
    names,
) where {F<:Function}
    sets = indices.prod.iterators
    T = eltype(indices.prod)
    N = fieldcount(T)
    # The names are known only at run time; their number is known from the sets.
    iva_names = NamedTuple{ntuple(i -> names[i]::Symbol, Val(N))}(sets)
    # Inferred element type, folded at compile time (`Base.return_types` is
    # reflection at run time)
    V = Core.Compiler.return_type(f, T)
    return IndexedVarArray{V,N,T}(
        f,
        Dictionary{T,V}(),
        iva_names,
        Vector{Dictionary}(undef, 2^N),
    )
end

function Base.firstindex(sa::IndexedVarArray, d)
    return first(sort(sa.index_names[d]))
end
function Base.lastindex(sa::IndexedVarArray, d)
    return last(sort(sa.index_names[d]))
end

function _parent_value(p::IndexedVarArray, k)
    d = _data(p)
    has, t = gettoken(d, k)
    has || throw(KeyError(k))
    return gettokenvalue(d, t)
end

# Override _view_matching_keys for IndexedVarArray parent: use index cache.
function _view_matching_keys(
    v::SparseArraySlice{P,V,NF,MT},
) where {P<:IndexedVarArray,V,NF,MT}
    return _select_cached(v.parent, v.mask)
end

# JuMP-efficient sum: build AffExpr directly via add_to_expression! for the
# standard VariableRef type. Custom AbstractVariableRef subtypes fall back to
# the generic slice sum implementation.
function Base.sum(v::SparseArraySlice{<:IndexedVarArray,VariableRef})
    result = zero(AffExpr)
    for k in _view_matching_keys(v)
        JuMP.add_to_expression!(result, v.parent[k])
    end
    return result
end
