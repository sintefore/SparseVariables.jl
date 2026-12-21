using Base: product
using Dictionaries
using HiGHS
using JuMP
using SparseVariables
using Test

const SV = SparseVariables

include("testdata.jl")

(; indices, lotus) = testdata1()

@testset "Select" begin
    @test SV.select(indices, (:, 1957)) == [lotus]
    @test SV.select(indices, (:, <(2000))) == [lotus]
    @test SV.select(indices, (:, <(2000)), (2, 1)) == [lotus]
    ntnames = (car = 1, year = 2)
    @test SV.select(indices, (; car = "lotus"), ntnames) == [lotus]
    @test SV.select(indices, (; year = 1957), ntnames) == [lotus]
    @test SV.select(indices, (year = 1957, car = "lotus"), ntnames) == [lotus]

    isenglish(x) = x in ["lotus", "aston martin"]
    @test SV.select(indices, (isenglish, :)) == [lotus]

    complex_query(c, y) = c in ["opel", "bmw"] && ((y > 2002) || (y <= 2000))
    complex_query(x) = complex_query(x...)
    @test length(SV.select(indices, complex_query)) == 4

    @test SV.select(indices, ("lotus", in([1957, 1962]))) == [lotus]
end

@testset "Permutations" begin
    for N in 1:10
        for K in 1:10
            @test SV._encode_permutation(SV._decode_permutation(N, K)) == K
        end
    end
    for N in 1:100
        t = tuple(collect(N:-1:1)...)
        @test SV._decode_permutation(N, SV._encode_permutation(t)) == t
    end
end

@testset "Named select" begin
    (; cars, years, colors, kms, indices) = testdata()

    m = Model()

    @variable(
        m,
        car_vars[maker=cars, year=years, color=colors, kms=kms];
        container = IndexedVarArray
    )
    @test typeof(car_vars) <:
          IndexedVarArray{VariableRef,4,Tuple{String,Int,String,Int}}

    for c in indices
        insertvar!(car_vars, c...)
    end

    # @test length(
    #     length(car_vars[year <=(1960), maker = x -> occursin(" ", x)]
    # ) == 1 #rolls royce
    # @test length(car_vars[maker = "lotus"]) == 1 # lotus
    # for (c, y, clr, km) in SV.kselect(car_vars, (; year = <(1960)))
    #     @test y < 1960
    # end
    # c = @constraint(m, sum(car_vars[(; year = <(1960))]) <= 1)
    # @test typeof(c) <: ConstraintRef
end

@testset "SparseArray" begin
    (; car_cost) = testdata1()
    @test typeof(car_cost) == SV.SparseArray{Int,2,Tuple{String,Int}}
    @test length(car_cost) == 5

    @test car_cost["bmw", 2001] == 200
    @test car_cost["bmw", 2003] == 0
    @test car_cost[endswith("s"), <(2000)] isa SparseArraySlice
    @test length(car_cost[endswith("s"), <(2000)]) == 1
    @test car_cost[endswith("s"), <(2000)]["lotus", 1957] == 500
    @test car_cost[endswith("s"), <(2000)]["bmw", 2001] == 0

    @test length(car_cost) == 5
    @test car_cost["lotus", 1957] == 500

    # show
    @test length(sprint(show, "text/plain", car_cost)) > 100
    @test occursin("SparseArray", sprint(show, "text/plain", car_cost))

    @test !occursin("SparseArray", sprint(show, car_cost))
    @test occursin("(\"bmw\", 2001) = 200", sprint(show, car_cost))

    # select
    @test length(SparseVariables.select(car_cost, ("ford", :))) == 2

    # summary
    @test startswith(sprint(summary, car_cost), "SparseArray{")

    # constructors
    @test typeof(SparseArray(Dict(1 => 2, 2 => 2))) ==
          SparseArray{Int,1,Tuple{Int}}
    @test typeof(SparseArray{Int,3}()) == SparseArray{Int,3,Tuple{Any,Any,Any}}
    @test length(SparseArray{Int,3}()) == 0
    @test typeof(SparseArray{Int,3,NTuple{3,String}}()) ==
          SparseArray{Int,3,Tuple{String,String,String}}
    @test length(SparseArray{Int,3,Tuple{String,String,String}}()) == 0

    # indexing
    indices = eachindex(car_cost)
    @test length(indices) == 5
    @test car_cost[first(indices)] == 200
end

@testset "Repurposed from SparseVarArray" begin
    (; cars, years, colors, kms) = testdata()
    (; car_cost) = testdata1()

    m = Model()
    @variable(m, y[c=cars, i=years]; container = IndexedVarArray)
    for (c, i) in collect(keys(car_cost))
        insertvar!(y, c, i)
    end

    @test typeof(y) <: IndexedVarArray{VariableRef,2,Tuple{String,Int}}

    @variable(m, w[c=cars, i=years], Bin; container = IndexedVarArray)
    for (c, i) in collect(keys(car_cost))
        insertvar!(w, c, i)
    end
    @test typeof(w) <: IndexedVarArray{VariableRef,2,Tuple{String,Int}}
    @test count(JuMP.is_binary(w[c, i]) for (c, i) in SV.select(w, "bmw", :)) ==
          2

    # @sparsevariable(m, z[c, i])
    # @test length(z) == 0
    # for c in ["opel", "tesla", "nikola"]
    #     insertvar!(z, c, 2002)
    # end
    # @test length(z) == 3

    # @constraint(m, con1, sum(y[c, i] + z[c, i] for c in cars, i in year) <= 300)
    # @test length(constraint_object(con1).func.terms) == 5

    # @constraint(
    #     m,
    #     con2[i in year],
    #     sum(car_cost[c, i] * y[c, i] for (c, i) in SV.select(y, :, i)) <= 300
    # )
    # @test length(constraint_object(con2[2001]).func.terms) == 2

    # @objective(m, Max, sum(z[c, i] + 2y[c, i] for c in cars, i in year))
    # @test length(objective_function(m).terms) == 5

    # c = @constraint(m, [i in year], sum(y[:, i]) <= 1)
    # @test isa(c, JuMP.Containers.DenseAxisArray)
    # @test isa(first(c), ConstraintRef)
    # @test length(c) == length(year)

    # insertvar!(z, "mazda", 1990)
    # @test length(z[:, begin:2000]) == 1
    # @test length(z[:, 2000:end]) == 3
    # @test length(z["mazda", 1990:2002]) == 1
end

@testset "IndexedVarArray" begin
    m = Model()
    (; cars, year, car_cost) = testdata1(false)

    @variable(m, z[cars=cars, year=year]; container = IndexedVarArray)

    for (cr, yr) in keys(car_cost)
        insertvar!(z, cr, yr)
    end
    @test length(z) == length(car_cost)
    # Add invalid set of values
    for (cr, yr) in keys(car_cost)
        # All should fail, either already added, or invalid keys
        @test_throws ErrorException insertvar!(z, cr, yr)
    end
    @test_throws BoundsError insertvar!(z, "lotus", 2001)
    @test_throws BoundsError insertvar!(z, "bmw", 1957)
    @test_throws BoundsError insertvar!(z, "bmw")
    # Messages are unchanged
    err = try
        insertvar!(z, "bmw", 2001)
    catch e
        e
    end
    @test err isa ErrorException
    @test sprint(showerror, err) == "(\"bmw\", 2001) already defined for array"
    @test startswith(
        sprint(summary, z),
        "IndexedVarArray{VariableRef, 2, Tuple{String, $Int}} with ",
    )
    # Slices of an IndexedVarArray have concrete value types
    @test eltype(values(z["bmw", :])) == VariableRef
    @test eltype(last.(pairs(z["bmw", :]))) == VariableRef

    # Slicing and lookup
    @test length(z["bmw", :]) == 2
    @test length(z[:, 2001]) == 2
    @test z[endswith("w"), isodd] isa SparseArraySlice
    @test length(z[endswith("w"), isodd]) == 1
    @test haskey(z[endswith("w"), isodd], ("bmw", 2001))
    @test !haskey(z[endswith("w"), isodd], ("bmw", 2002))

    @test typeof(z["bmw", 2001]) == VariableRef
    @test z["bmw", 20] == 0

    # Unsafe also works
    unsafe_insertvar!(z, "lotus", 1957)
    @test length(z) == 5

    # Alternative constructor
    @variable(m, z2[cars=cars, year=year], container = IndexedVarArray)
    for k in keys(car_cost)
        insertvar!(z2, k...)
    end
    @test length(z2) == length(car_cost)

    # Larger number of variables (to test caching)
    (; cars, years, colors, kms, indices) = testdata(2000)

    @variable(
        m,
        z3[cars=cars, year=years, color=colors, km=kms];
        container = IndexedVarArray
    )
    for k in indices
        insertvar!(z3, k...)
    end
    # Test with integer index
    @test length(z3[:, 1994, :, :]) ==
          length(filter(x -> x[2] == 1994, indices))
    # Test with string index
    @test length(z3["bmw", :, :, :]) ==
          length(filter(x -> x[1] == "bmw", indices))

    @test length(z3.index_cache[4]) == length(unique(i[2] for i in indices))
    SparseVariables.clear_cache!(z3)
    @test length(z3.index_cache[4]) == 0

    # Begin/End
    @test length(z3[:, begin:2000, :, :]) ==
          length(filter(x -> x[2] <= 2000, indices))
    @test length(z3[:, 1990:end, :, :]) ==
          length(filter(x -> x[2] >= 1990, indices))
    @test length(z3[:, 1990:2000, :, :]) ==
          length(filter(x -> x[2] >= 1990 && x[2] <= 2000, indices))
end

@testset "Tables IndexedVarArray" begin
    (; cars, year, car_cost) = testdata1(false)

    m = Model()
    @variable(m, y[car=cars, year=year] >= 0; container = IndexedVarArray)
    for c in cars
        insertvar!(y, c, 2002)
    end
    @constraint(m, sum(y[:, :]) <= 300)
    @constraint(
        m,
        [i in year],
        sum(car_cost[c, i] * y[c, i] for (c, i) in SV.select(y, :, i)) <= 200
    )

    @objective(m, Max, sum(y[c, i] for c in cars, i in year))

    set_optimizer(m, HiGHS.Optimizer)
    set_optimizer_attribute(m, MOI.Silent(), true)
    optimize!(m)

    tab = JuMP.Containers.rowtable(value, y)

    T = NamedTuple{(:car, :year, :value),Tuple{String,Int,Float64}}
    @test tab isa Vector{T}

    @test length(tab) == 3
    r = tab[1]
    @test r.car == "ford"
    @test r.year == 2002
    @test r.value == 300.0

    tab_cust =
        JuMP.Containers.rowtable(value, y; header = [:Car, :Year, :Value])
    r = first(tab_cust)
    @test r.Car == "ford"
    @test r.Year == 2002
    @test r.Value == 300.0
end

@testset "JuMP extension" begin

    # Test JuMP Extension
    m = Model()
    @variable(m, x[i=1:3, j=100:102] >= 0, container = IndexedVarArray)
    @test length(x) == 0
    insertvar!(x, 1, 100)
    @test length(x) == 1
    unsafe_insertvar!(x, 2, 102)
    @test length(x) == 2

    insertvar!(x, UnsafeInsert(), 2, 103)
    @test length(x) == 3

    # When no names are provided
    @variable(m, y[1:3, 100:102] >= 0, container = IndexedVarArray)
    @test length(y) == 0
    insertvar!(y, 1, 100)
    @test length(y) == 1
    unsafe_insertvar!(y, 2, 102)
    @test length(y) == 2
end

# Mockup of custom variable type
struct MockVariable <: JuMP.AbstractVariable
    var::JuMP.ScalarVariable
end

struct MockVariableRef <: JuMP.AbstractVariableRef
    v::VariableRef
end

JuMP.name(mv::MockVariableRef) = JuMP.name(mv.v)

struct Mocking end

function JuMP.build_variable(::Function, info::JuMP.VariableInfo, _::Mocking)
    return MockVariable(JuMP.ScalarVariable(info))
end

function JuMP.add_variable(model::Model, x::MockVariable, name::String)
    variable = JuMP.add_variable(model, x.var, name)
    return MockVariableRef(variable)
end

@testset "Custom VariableRef" begin
    m = Model()
    @variable(
        m,
        x[i=1:3, j=100:102] >= 0,
        Mocking(),
        container = IndexedVarArray
    )
    @test length(x) == 0
    insertvar!(x, 1, 101)
    @test length(x) == 1
    @test typeof(first(x[:, :])) <: MockVariableRef
    insertvar!(x, 1, 100)
    @test length(x) == 2
    @test sum(x) == sum(x[:, :])
    @test typeof(sum(x)) <: GenericAffExpr{Float64,MockVariableRef}
end

const _test_sa = testdata_sa()

@testset "SparseArraySlice cache invalidation" begin
    sa = SparseArray(
        Dict(
            ("ford", 2000) => 100,
            ("ford", 2001) => 150,
            ("bmw", 2001) => 200,
        ),
    )

    v = slice(sa, "ford", :)
    @test length(v) == 2

    # Add a matching entry through the slice
    v[(2002,)] = 175
    @test length(v) == 3              # cache invalidated + recomputed
    @test v[(2002,)] == 175
    @test Set(keys(v)) == Set([(2000,), (2001,), (2002,)])
    @test sort(values(v)) == [100, 150, 175]
    @test sum(v) == 100 + 150 + 175

    # Add another matching entry using splatted setindex!
    v[2003] = 50
    @test length(v) == 4
    @test v[2003] == 50
    @test sa["ford", 2003] == 50     # parent updated
    @test length(sa) == 5

    # Update an existing free key: count unchanged, value refreshed
    v[(2000,)] = 999
    @test length(v) == 4
    @test v[(2000,)] == 999

    # Mutating through the slice must not affect a non-matching dim
    @test v[(2001,)] == 150
    @test sa["bmw", 2001] == 200
end

@testset "SparseArraySlice on SparseArray" begin
    sa = _test_sa

    # _keytype
    @test SV._keytype(sa) == Tuple{String,Int}

    # Types
    v = slice(sa, "ford", :)
    @test v isa SparseArraySlice
    @test v isa SV.AbstractSparseArray
    @test SV._keytype(v) == Tuple{Int}       # projected key type
    @test eltype(v) == Int

    # length
    @test length(slice(sa, "ford", :)) == 2
    @test length(slice(sa, :, 2001)) == 2
    @test length(slice(sa, :, :)) == 5
    @test length(slice(sa, "xxx", :)) == 0

    # keys / values / eachindex / pairs
    ks = sort(keys(v))
    @test ks == [(2000,), (2001,)]
    @test eachindex(v) == keys(v)
    @test sort(values(v)) == [100, 150]
    ps = Dict(pairs(v))
    @test ps[(2000,)] == 100
    @test ps[(2001,)] == 150

    # getindex
    @test v[(2000,)] == 100    # FT-tuple
    @test v[NTuple{1,Any}((2001,))] == 150  # NTuple{NF,Any}
    @test v[2000] == 100    # splatted (NF==1)
    @test v[2001] == 150

    v2 = slice(sa, :, :)                   # NF==2
    @test v2["ford", 2000] == 100
    @test v2["bmw", 2002] == 300

    # haskey
    @test haskey(v, (2000,))
    @test !haskey(v, (1999,))

    # sum
    @test sum(v) == 250
    @test sum(slice(sa, :, 2001)) == 350
    @test sum(slice(sa, "xxx", :)) == 0

    # firstindex / lastindex (d = free-dimension index, 1:NF)
    @test SV.firstindex(v, 1) == 2000
    @test SV.lastindex(v, 1) == 2001

    # iteration (values only)
    @test sum(val for val in v) == 250
    @test Base.IteratorSize(typeof(v)) == Base.HasLength()
    @test Base.IteratorEltype(typeof(v)) == Base.HasEltype()

    # setindex
    v2["bmw", 2002] = 200
    @test v2["bmw", 2002] == 200
    @test sa["bmw", 2002] == 200
    v2[("bmw", 2002)] = 300
    @test v2[("bmw", 2002)] == 300
    @test sa[("bmw", 2002)] == 300

    # show / summary
    @test occursin("SparseArraySlice", sprint(summary, v))
    @test occursin("matching (\"ford\", Colon())", sprint(summary, v))
    @test occursin("(2000,) => 100", sprint(show, MIME("text/plain"), v))
    @test occursin("(2001,) => 150", sprint(show, MIME("text/plain"), v))

    # wrong mask length
    @test_throws BoundsError slice(sa, "ford", :, :)

    # empty slice
    ve = slice(sa, "xxx", :)
    @test length(ve) == 0
    @test isempty(keys(ve))
    @test isempty(values(ve))
    @test sum(ve) == 0
end

@testset "SparseArraySlice on IndexedVarArray" begin
    (; cars, year, car_cost) = testdata1(false)
    m = Model()
    @variable(m, x[c=cars, y=year]; container = IndexedVarArray)
    for k in keys(car_cost)
        insertvar!(x, k...)
    end

    v = slice(x, "ford", :)

    # type and _keytype
    @test v isa SparseArraySlice
    @test SV._keytype(x) == Tuple{String,Int}
    @test SV._keytype(v) == Tuple{Int}

    # length / keys
    @test length(v) == 2
    @test sort(keys(v)) == [(2000,), (2001,)]

    # JuMP sum returns AffExpr
    @test sum(v) isa AffExpr
    @test length(sum(v).terms) == 2

    @test sum(slice(x, :, 2001)) isa AffExpr
    @test length(sum(slice(x, :, 2001)).terms) == 2

    # empty JuMP slice sum returns zero(AffExpr)
    @test sum(slice(x, "xxx", :)) == zero(AffExpr)
end

@testset "Broadcasting SparseArray" begin
    sa = _test_sa

    # scalar broadcast
    r = sa .* 2
    @test r isa SparseArray
    @test length(r) == 5
    @test r["ford", 2000] == 200
    @test r["lotus", 1957] == 1000

    r2 = 2 .* sa
    @test r2["bmw", 2001] == 400

    r3 = sa .+ 10
    @test r3["ford", 2001] == 160

    # element-wise binary
    r4 = sa .+ sa
    @test r4["ford", 2000] == 200
    @test r4["bmw", 2002] == 600

    # function broadcast
    r5 = sqrt.(sa .* 1.0)
    @test r5 isa SparseArray
    @test r5["ford", 2000] ≈ sqrt(100.0)

    # result type
    @test Base.BroadcastStyle(typeof(sa)) isa SV.SparseBroadcastStyle

    # key mismatch error
    sa2 = SparseArray(Dict(("a", 1) => 1))
    @test_throws ArgumentError sa .+ sa2

    # empty array broadcast
    empty_sa = SparseArray(Dictionary{Tuple{String,Int},Int}())
    r_empty = empty_sa .* 2
    @test r_empty isa SparseArray
    @test length(r_empty) == 0
end

@testset "Broadcasting SparseArray with JuMP scalar" begin
    sa = _test_sa            # SparseArray{Int} keyed by (String, Int)
    m = Model()
    @variable(m, t)

    # sa .* scalar-variable
    ra = sa .* t
    @test ra isa SparseArray
    @test eltype(ra) <: JuMP.AbstractJuMPScalar
    @test JuMP.isequal_canonical(ra["ford", 2000], 100 * t)
    @test length(ra) == length(sa)

    # scalar-variable on the left
    ra2 = t .* sa
    @test JuMP.isequal_canonical(ra2["bmw", 2001], 200 * t)

    # sa .+ scalar-expression
    rb = sa .+ (2t + 1)
    @test rb isa SparseArray
    @test JuMP.isequal_canonical(rb["ford", 2000], 100 + 2t + 1)
end

@testset "Broadcasting SparseArraySlice" begin
    sa = _test_sa

    v = slice(sa, "ford", :)
    r = v .* 2
    @test r isa SparseArray
    @test length(r) == 2
    @test r[(2000,)] == 200
    @test r[(2001,)] == 300

    # slice .+ slice (same keys)
    r2 = v .+ v
    @test r2[(2000,)] == 200

    # NF=2 slice broadcast
    v2 = slice(sa, :, :)
    r3 = v2 .* 3
    @test r3["ford", 2000] == 300
    @test r3["lotus", 1957] == 1500

    # key mismatch between two slices
    vbmw = slice(sa, "bmw", :)
    @test_throws ArgumentError v .+ vbmw
end

@testset "Broadcasting IndexedVarArray" begin
    (; cars, year, car_cost) = testdata1(false)
    m = Model()
    @variable(m, x[c=cars, y=year] >= 0; container = IndexedVarArray)
    for k in keys(car_cost)
        insertvar!(x, k...)
    end
    @objective(m, Min, sum(x[c, y] for (c, y) in keys(car_cost)))
    @constraint(m, sum(x[:, :]) == 1)
    set_optimizer(m, HiGHS.Optimizer)
    set_optimizer_attribute(m, MOI.Silent(), true)
    optimize!(m)

    # value.(iva) → SparseArray
    vals = value.(x)
    @test vals isa SparseArray
    @test length(vals) == length(x)
    @test isapprox(sum(values(vals)), 1.0; atol = 1e-6)

    # value.(slice) → SparseArray with projected keys
    vslice = value.(slice(x, "ford", :))
    @test vslice isa SparseArray
    @test length(vslice) == 2
    @test eltype(vslice) == Float64

    # iva .+ iva → SparseArray{AffExpr}
    aff = x .+ x
    @test aff isa SparseArray
    @test length(aff) == length(x)
    @test first(values(aff)) isa AffExpr

    # key mismatch error
    m2 = Model()
    @variable(m2, y[c=["lotus"], yr=[1957]]; container = IndexedVarArray)
    insertvar!(y, "lotus", 1957)
    @test_throws ArgumentError x .+ y
end

@testset "Bulk insertion with unsafe_insertvars!" begin
    keys3 = [(i, (3i) % 7 + 1, (5i) % 11 + 1) for i in 1:150]
    m = Model()
    @variable(m, x[i=1:150, j=1:7, k=1:11]; container = IndexedVarArray)
    @variable(m, y[i=1:150, j=1:7, k=1:11]; container = IndexedVarArray)
    for k in keys3
        unsafe_insertvar!(x, k...)
    end
    @test unsafe_insertvars!(y, keys3) === y
    @test collect(keys(y)) == collect(keys(x)) == keys3
    @test num_variables(m) == 2 * length(keys3)
    @test y[keys3[1]...] isa VariableRef
    @test name(y[keys3[1]...]) == "y[1,4,6]"

    # The cache (used from 100 entries) is cleared: slices see the new entries
    @test length(y[:, 4, :]) == count(k -> k[2] == 4, keys3)
    more = [(i, 4, 1) for i in 1:150 if !((i, 4, 1) in keys3)]
    unsafe_insertvars!(y, more)
    @test length(y[:, 4, :]) == count(k -> k[2] == 4, keys3) + length(more)
    @test length(y) == length(keys3) + length(more)

    # An index already there gets a new variable, as with unsafe_insertvar!
    old = y[keys3[1]...]
    unsafe_insertvars!(y, keys3[1:1])
    @test y[keys3[1]...] != old
    @test length(y) == length(keys3) + length(more)

    # Twice in the same call: an error
    @test_throws Dictionaries.IndexError unsafe_insertvars!(
        y,
        [(1, 1, 1), (1, 1, 1)],
    )
end

@testset "show" begin
    m = Model()
    @variable(m, y[c=["a", "b"], t=1:30]; container = IndexedVarArray)
    for t in 1:3
        insertvar!(y, "a", t)
    end
    s = "{(\"a\", 1) = y[a,1], (\"a\", 2) = y[a,2], (\"a\", 3) = y[a,3]}"
    @test sprint(show, y) == s
    @test sprint(print, y) == s
    @test sprint(show, MIME("text/plain"), y) ==
          "IndexedVarArray{VariableRef, 2, Tuple{String, $Int}} with 3 " *
          "entries:\n" *
          s
    @test sprint(show, MIME("text/plain"), y["a", :]) ==
          "SparseArraySlice with 3 entries matching (\"a\", Colon()):\n" *
          "[(1,) => y[a,1], (2,) => y[a,2], (3,) => y[a,3]]"
    @test sprint(show, y[:, isodd]) ==
          "SparseArraySlice with 2 entries matching (Colon(), isodd)"
    # Symbol keys and an empty array
    sy = SparseArray(Dict((:x, 1) => 1.0))
    @test sprint(show, sy) == "{(:x, 1) = 1.0}"
    @test sprint(show, SparseArray{Int,1,Tuple{Int}}()) == "{}"
    @test sprint(show, MIME("text/plain"), SparseArray{Int,1,Tuple{Int}}()) ==
          "SparseArray{$Int, 1, Tuple{$Int}} with 0 entries"
    # More than 20 entries: the first and last 10 in text/plain
    sa = SparseArray(Dictionary([(k,) for k in 1:25], collect(1:25)))
    str = sprint(show, MIME("text/plain"), sa)
    @test endswith(
        str,
        "entries:\n{" *
        join(("($k,) = $k" for k in 1:10), ", ") *
        "}\n ⋮\n{" *
        join(("($k,) = $k" for k in 16:25), ", ") *
        "}",
    )
    @test sprint(show, sa) ==
          "{" * join(("($k,) = $k" for k in 1:25), ", ") * "}"
end

@testset "select on a Dictionary and with a run-time permutation" begin
    ks = [(isodd(k) ? "lotus" : "bmw", 1950 + k) for k in 1:20]
    d = Dictionary(ks, collect(1:20))
    @test SV.select(d, ("bmw", :)) == getindices(d, Indices(ks[2:2:20]))
    @test SV.select(d, ("bmw", :)) isa Dictionary{Tuple{String,Int},Int}
    @test SV.select(keys(d), (:, >(1965))) == Indices(ks[16:20])
    for perm in ((1, 2), (2, 1))
        p = Base.inferencebarrier(perm)   # a run-time value
        @test SV.select(ks, ("lotus", <(1960)), p) ==
              SV.select(ks, ("lotus", <(1960)))
    end
    @test SV.permfromnames((a = 1, b = 2, c = 3), (:c,)) == (3, 1, 2)
    @test SV.permfromnames((a = 1, b = 2, c = 3), [:b, :a]) == (2, 1, 3)
end

@testset "All-colon slice of IndexedVarArray around the cache cutoff" begin
    # The index cache is used from 100 entries on; an all-colon slice must not
    # use it (it has no cache position).
    for n in (98, 99, 100, 101, 250)
        m = Model()
        @variable(m, x[i=1:n, j=1:2]; container = IndexedVarArray)
        for i in 1:n
            insertvar!(x, i, 1)
        end
        @test length(x[:, :]) == n
        @test Set(keys(x[:, :])) == Set((i, 1) for i in 1:n)
        @test length(x[:, 1]) == n   # cached path (for n >= 100) still works
        @test length(x[:, 2]) == 0
        @test sum(x[:, :]) == sum(x[i, 1] for i in 1:n)
        @variable(m, y[i=1:n, j=1:2, k=1:2]; container = IndexedVarArray)
        for i in 1:n
            insertvar!(y, i, 1, 2)
        end
        @test length(y[:, :, :]) == n
        @test length(y[:, 1, :]) == n
    end
end

@testset "All-colon slice of IndexedVarArray with the cache forced" begin
    # From #51 (Truls Flatberg): cutoff 0 sends every selection to the cache
    # path, so a small array covers it
    (; cars, year, car_cost) = testdata1(false)
    m = Model()
    @variable(m, x[c=cars, y=year]; container = IndexedVarArray)
    for k in keys(car_cost)
        insertvar!(x, k...)
    end
    n = length(x)
    old_cutoff = SV._CACHE_CUTOFF
    try
        SV.set_cache_cutoff!(0)
        @test length(SV.select(x, :, :)) == n
        sl = x[:, :]
        @test sl isa SparseArraySlice
        @test length(sl) == n
        @test sum(sl) isa AffExpr
        @test length(slice(x, :, :)) == n
        @test length(SV.select(x, "ford", :)) == 2
        @test length(SV.select(x, :, 2001)) == 2
    finally
        SV.set_cache_cutoff!(old_cutoff)
    end
end

@testset "Index names of IndexedVarArray as values" begin
    (; cars, year) = testdata1(false)
    m = Model()
    @variable(m, x[c=cars, y=year]; container = IndexedVarArray)
    # The fields have concrete types: no type is made from the names when the
    # array is created
    @test all(isconcretetype, fieldtypes(typeof(x)))
    # The construction is inferred
    f = (c, y) -> @variable(m)
    indices = JuMP.Containers.vectorized_product(cars, year)
    y = @inferred JuMP.Containers.container(
        f,
        indices,
        IndexedVarArray,
        Any[:c, :y],
    )
    @test y isa IndexedVarArray{VariableRef,2,Tuple{String,Int},typeof(f)}
    @test all(isconcretetype, fieldtypes(typeof(y)))
    @test SV._index_sets(y) === (cars, year)
    @test y.index_names === (c = cars, y = year)
    # The names as before: `index_names` is the `NamedTuple` of the index sets
    @test x.index_names === (c = cars, y = year)
    @test keys(x.index_names) == (:c, :y)
    @test :index_names in propertynames(x)
    @test firstindex(x, :y) == firstindex(x, 2) == minimum(year)
    @test lastindex(x, :c) == lastindex(x, 1) == maximum(cars)
    @test_throws Exception firstindex(x, :z)
    # Without names (anonymous indices from the macro)
    @variable(m, z[cars, year]; container = IndexedVarArray)
    @test length(z.index_names) == 2
    @test keys(z.index_names) == getfield(z, :names)
    # The constructor with a `NamedTuple`
    w = IndexedVarArray{VariableRef,2,Tuple{String,Int}}(
        f,
        Dictionary{Tuple{String,Int},VariableRef}(),
        (c = cars, y = year),
        Vector{Dictionary}(undef, 4),
    )
    @test w.index_names === x.index_names
    insertvar!(w, first(cars), first(year))
    @test length(w) == 1
    @test_throws BoundsError insertvar!(w, "lotus", 2001)
end
